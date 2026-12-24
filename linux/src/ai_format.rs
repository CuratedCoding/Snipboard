//! The AI box's requests from start to finish: about the look of the text (done by SnipBoard itself when plainly
//! worded, else by a model that calls the writing tools), about a picture, and ordinary ones. Follows the Mac app's
//! AIRunner.format and AIRunner.transform. Each step is a job in ai_run under the same number, so Stop works
//! throughout.

use std::cell::RefCell;
use std::collections::VecDeque;
use std::rc::Rc;

use crate::ai::{self, Profile, Work};
use crate::ai_run::{self, Ask, Event, Sink};
use crate::format::{self, Call, TileEditor, DRAWING_INSTRUCTIONS};
use crate::pictures::{self, PictureServer};
use crate::restyle;

const NO_PICTURES: &str = "The built-in models can't draw. Add a picture server in Settings > AI to make new pictures.";
/// The list of tools is about 1,100 tokens; a picture up to about 1,100.
const TOOLS_ROOM: usize = 1200;
const PICTURE_ROOM: usize = 1400;
/// A model that can see gets at most this many pixels a side (more only takes longer).
const SEEN_PIXELS: u32 = 1000;

/// The tile being changed, and the writing tools used on it (None: the request wasn't about the look).
pub struct Tile {
    pub editor: TileEditor,
    pub calls: Option<Vec<Call>>,
}
pub type SharedTile = Rc<RefCell<Tile>>;

#[derive(Clone)]
struct Run {
    job: i32,
    tile: SharedTile,
    sink: Sink,
    work: Work,
}

impl Run {
    fn progress(&self, preview: String, model: &str) {
        (self.sink)(Event::Progress { phase: "writing".into(), preview, model: model.into() });
    }
    fn fail(&self, message: impl Into<String>, model: &str) {
        (self.sink)(Event::Done { ok: false, text: String::new(), message: message.into(), model: model.into() });
    }
    /// The tile is finished. `notes`: remarks from the request; the editor's own follow them.
    fn finish(&self, mut notes: Vec<String>, model: &str, nothing: &str) {
        let (text, changed) = {
            let t = self.tile.borrow();
            notes.extend(t.editor.notes.iter().cloned());
            (t.editor.plain_words(), !t.editor.done.is_empty())
        };
        notes.retain(|n| !n.is_empty());
        let message = notes.join(" ");
        if changed {
            (self.sink)(Event::Done { ok: true, text, message, model: model.into() });
        } else {
            self.fail(if message.is_empty() { nothing.to_string() } else { message }, model);
        }
    }
}

/// Carries out a request on a tile. `picture`: the tile is a picture (its PNG), and `work.text` is what was read from
/// it (it may be empty). When Done is ok, `tile` holds the result.
pub fn run(job: i32, chain: Vec<Profile>, tile: SharedTile, work: Work, picture: Option<Vec<u8>>, sink: Sink) {
    let r = Run { job, tile, sink, work };
    if r.tile.borrow().editor.is_for_tools() {
        if r.work.text.trim().is_empty() {
            return r.fail("No text was found in this picture.", "");
        }
        format(r, chain);
    } else {
        transform(r, chain, picture);
    }
}

/// A request that rewrites the words (or asks about a picture).
fn transform(r: Run, chain: Vec<Profile>, picture: Option<Vec<u8>>) {
    let mut work = r.work.clone();
    let mut chain = chain;
    if let Some(png) = picture {
        // The main model if it can see; or, for a picture without text, the first backup that can.
        let empty = work.text.trim().is_empty();
        let seer = chain.iter().take(if empty { chain.len() } else { 1 }).find(|p| p.engine == "builtin" && crate::builtin::eyes_file(&p.model).is_some()).cloned();
        let seen = seer.and_then(|p| Some((p, crate::qt_clipboard::png_of(&png, SEEN_PIXELS, true)?.0)));
        if let Some((p, small)) = seen {
            chain = vec![p];
            work = Work {
                user: Some(format!("INSTRUCTION: {}", work.instruction)),
                instruction: work.instruction,
                temperature: ai::EXACT,
                system: Some(ai::PICTURE_INSTRUCTIONS),
                picture: Some(std::sync::Arc::new(small)),
                extra: PICTURE_ROOM,
                ..Default::default()
            };
        } else if empty {
            return r.fail("No text was found in this picture. To ask about what it shows, use the built-in model Qwen3.5 0.8B (Settings > AI).", "");
        } else {
            work.system = Some(ai::PICTURE_TEXT_INSTRUCTIONS);
        }
    }
    words(r, chain, work, None);
}

/// Asks for new words and puts them on the tile; `look` is then done to them.
fn words(r: Run, chain: Vec<Profile>, work: Work, look: Option<String>) {
    let (job, sink) = (r.job, r.sink.clone());
    ai_run::chat(
        job,
        chain,
        Ask::Transform(work),
        Rc::new(move |ev| match ev {
            Event::Done { ok: true, text, message, model } => {
                {
                    let mut t = r.tile.borrow_mut();
                    t.editor.replace_words(&text);
                    if let Some(l) = &look {
                        t.calls = t.editor.apply_plainly(Some(l));
                    }
                }
                r.finish(vec![message], &model, "The model returned nothing. Try rewording the request.");
            }
            other => sink(other),
        }),
    );
}

/// A request about the look of the text.
fn format(r: Run, chain: Vec<Profile>) {
    const NOTHING: &str = "Nothing changed. Try rewording the request.";
    let (plainly, subject) = {
        let mut t = r.tile.borrow_mut();
        let calls = t.editor.apply_plainly(None);
        let plainly = calls.is_some();
        t.calls = Some(calls.unwrap_or_default());
        (plainly, t.editor.drawings.first().cloned())
    };
    if plainly && subject.is_none() {
        return r.finish(Vec::new(), "", NOTHING);
    }
    let server = ai_run::config().pictures;
    let builtin_only = chain.iter().all(|p| p.engine == "builtin");
    // A new picture needs the picture server, not the model.
    if let Some(subject) = subject.filter(|_| server.is_some() || builtin_only) {
        let Some(server) = server else { return r.fail(NO_PICTURES, "") };
        return new_picture(r, server, subject, String::new(), |r, problem| match problem {
            Some(e) => r.fail(e, ""),
            None => r.finish(Vec::new(), "", NOTHING),
        });
    }
    let two = r.tile.borrow().editor.rewrite_then_look();
    if let Some((rewrite, look)) = two {
        let work = Work { instruction: rewrite, ..r.work.clone() };
        return words(r, chain, work, Some(look));
    }
    r.tile.borrow_mut().editor.start_again();
    let first = chain.first().map(|p| p.name.clone()).unwrap_or_default();
    let able: Vec<Profile> = chain.into_iter().filter(|p| p.engine != "builtin" || crate::builtin::catalog(&p.model).is_none_or(|m| m.formats)).collect();
    if able.is_empty() {
        return r.fail(format!("“{first}” can only do plainly worded changes, such as “make it bold” or “underline Saturday”. For this one, use Qwen3 1.7B or a model on a server (Settings > AI)."), &first);
    }
    let work = Work { tools: true, extra: TOOLS_ROOM, ..r.work.clone() };
    let (job, sink) = (r.job, r.sink.clone());
    ai_run::chat(
        job,
        able,
        Ask::Transform(work),
        Rc::new(move |ev| match ev {
            Event::Calls { calls, notes, profile } => {
                let subjects = {
                    let mut t = r.tile.borrow_mut();
                    t.editor.apply(&calls);
                    t.calls = Some(calls);
                    t.editor.drawings.iter().cloned().collect()
                };
                draw_all(r.clone(), *profile, subjects, notes);
            }
            // Words instead of tools; the note says so.
            Event::Done { ok: true, text, message, model } => {
                {
                    let mut t = r.tile.borrow_mut();
                    t.editor.replace_words(&text);
                    t.calls = Some(Vec::new());
                }
                r.finish(vec![message], &model, NOTHING);
            }
            other => sink(other),
        }),
    );
}

/// The new pictures a model asked for, one after the other.
fn draw_all(r: Run, p: Profile, mut subjects: VecDeque<String>, notes: Vec<String>) {
    let Some(subject) = subjects.pop_front() else {
        return r.finish(notes, &p.name, "The model didn't change anything. Try rewording the request.");
    };
    let next = move |r: Run, problem: Option<String>, p: Profile| {
        if let Some(e) = problem {
            r.tile.borrow_mut().editor.add_note(e);
        }
        draw_all(r, p, subjects, notes);
    };
    if let Some(server) = ai_run::config().pictures {
        let model = p.name.clone();
        new_picture(r, server, subject, model, move |r, e| next(r, e, p));
    } else if p.engine == "builtin" {
        // Tested 2026-12-18: neither built-in model can draw.
        next(r, Some(NO_PICTURES.into()), p);
    } else {
        let work = Work {
            user: Some(format!("Draw {subject}.")),
            temperature: r.work.temperature,
            system: Some(DRAWING_INSTRUCTIONS),
            ..Default::default()
        };
        let (job, sink) = (r.job, r.sink.clone());
        let next = RefCell::new(Some(next));
        ai_run::chat(
            job,
            vec![p.clone()],
            Ask::Transform(work),
            Rc::new(move |ev| {
                let picture = match ev {
                    Event::Done { ok, text, .. } => if ok { restyle::drawn_picture(&text) } else { None },
                    other => return sink(other),
                };
                let Some(next) = next.borrow_mut().take() else { return };
                let problem = match picture {
                    Some(pic) => {
                        r.tile.borrow_mut().editor.add_picture(pic);
                        None
                    }
                    None => Some(format!("“{}” couldn't draw {}. Try something simpler, or add a picture server in Settings > AI.", p.name, format::subject_name(&subject))),
                };
                next(r.clone(), problem, p.clone());
            }),
        );
    }
}

/// Asks the picture server for a picture and puts it on the tile; `then` gets the problem, if there was one.
fn new_picture(r: Run, server: PictureServer, subject: String, model: String, then: impl FnOnce(Run, Option<String>) + 'static) {
    let key = match ai_run::picture_key(&server) {
        Ok(k) => k,
        Err(e) => return then(r, Some(format!("The picture server's API key couldn't be read: {e}"))),
    };
    r.progress(match format::subject_name(&subject) {
        s if s == subject => format!("Making a picture of {s}…"),
        s => format!("Making {s}…"),
    }, &model);
    pictures::draw(
        r.job,
        &server,
        &key,
        &subject,
        Box::new(move |made| {
            let problem = match made {
                Ok(p) => {
                    r.tile.borrow_mut().editor.add_picture(p);
                    None
                }
                Err(e) => Some(e),
            };
            then(r, problem)
        }),
    );
}
