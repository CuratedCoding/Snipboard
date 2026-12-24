//! Reads a plainly worded request about the look of the text ("make Saturday bold", "Georgia, size 14, centred")
//! without a model: exact and instant. Every word has to be understood, otherwise the answer is None and the model gets
//! the request. (Small models got about 7 of 10 such requests right on their own, 2026-12-18.) Follows the Mac app's
//! ClipPlainLook.swift.

use std::collections::HashSet;
use std::ops::Range;

use crate::format::{self, bare, matches, places_of, re, Call, COLORS};

#[derive(Debug, Clone)]
pub struct PlainLook {
    pub calls: Vec<Call>,
    /// The parts of the text the request names; None for all of it.
    pub places: Option<Vec<Range<usize>>>,
    /// The request says which part it's for, or plainly says all of it.
    pub clear: bool,
}

/// A request as steps: the whole of it, or its halves around an "and" or a comma when each says what it's for
/// ("make the title bold and underline the last line").
pub fn steps(request: &str, text: &[char]) -> Option<Vec<String>> {
    if request.chars().count() > 300 {
        return None;
    }
    split(request, text, &mut HashSet::new())
}

/// `failed`: the ends of the request (by length) that are known not to be understood, so each is tried only once.
fn split(request: &str, text: &[char], failed: &mut HashSet<usize>) -> Option<Vec<String>> {
    if read(request, text).is_some() {
        return Some(vec![request.to_string()]);
    }
    if failed.contains(&request.len()) {
        return None;
    }
    for m in re(r",? and |, ").find_iter(request) {
        let (a, b) = (&request[..m.start()], &request[m.end()..]);
        let Some(first) = read(a, text) else { continue };
        if !first.clear && !matches(a, r"\b(it|this|list)\b") {
            continue;
        }
        // "Make it Georgia and bold, and highlight Saturday": "bold" belongs to what comes before it, not to Saturday.
        if let Some(next) = re(r",? and |, ").find(b) {
            let piece = &b[..next.start()];
            if !matches(piece, r"^\W*(underline|highlight|strike|cent(er|re)|align|justify|make|put|set|turn|change|add|use|give)\b")
                && read(piece, text).is_some_and(|p| !p.clear)
            {
                continue;
            }
        }
        let Some(more) = split(b, text, failed) else { continue };
        if more.iter().all(|s| read(s, text).is_some_and(|p| p.clear)) {
            return Some(std::iter::once(a.to_string()).chain(more).collect());
        }
    }
    failed.insert(request.len());
    None
}

/// "Translate it and make it bold": the part that rewrites, for the model, and the look to give the result.
pub fn after_rewriting(request: &str, text: &[char]) -> Option<(String, String)> {
    for m in re(r",? (and|then)( then)? |, ").find_iter(request) {
        let (a, b) = (&request[..m.start()], &request[m.end()..]);
        if a.split_whitespace().count() > 1
            && !format::wanted(a)
            && matches(a, r"translat|fix|correct|re-?(write|word|phrase)|short|long|summar|expand|simpl|formal|friend|polite|tone|casual|professional|spell|gramm|typo|proofread|improve|capital|upper ?case|lower ?case")
            && read(b, text).is_some_and(|p| p.places.is_none())
        {
            return Some((a.to_string(), b.to_string()));
        }
    }
    None
}

const FILLERS: &str = " a an the this it its to in into as of with and also then please can could would you i i'd i'll id like want let's lets me my for \
make turn put set change use give have get be show format style text font fonts typeface colour color coloured colored colours colors \
word words phrase letters letter type written all both tile note message is on result ";
const LOOKS: &str = " bold italic italics underline underlined strikethrough highlight highlighted center centre centered centred left right justify justified \
heading list bullet bulleted numbered size spacing spaced single double aligned align dark light bright ";

fn filler(w: &str) -> bool {
    !w.is_empty() && FILLERS.contains(&format!(" {w} "))
}
fn look_word(w: &str) -> bool {
    !w.is_empty() && (LOOKS.contains(&format!(" {w} ")) || COLORS.iter().any(|c| c.0.split(' ').any(|p| p == w)))
}

/// Stands where something was taken out, so the words around it aren't read as one.
const CUT: char = '\u{1}';
/// Stands where words of the text were.
const SPOT: char = '\u{2}';

/// Takes the first match out of the request and gives its groups ("" for one that didn't take part).
fn take(r: &mut String, pattern: &str) -> Option<Vec<String>> {
    let x = re(pattern);
    let c = x.captures(r)?;
    let groups: Vec<String> = c.iter().map(|g| g.map(|g| g.as_str().to_string()).unwrap_or_default()).collect();
    let whole = c.get(0)?.range();
    drop(c);
    r.replace_range(whole, &format!(" {CUT} "));
    Some(groups)
}

pub fn read(request: &str, text: &[char]) -> Option<PlainLook> {
    if text.is_empty() || request.chars().count() >= 200 || format::is_question(request) || request.contains([CUT, SPOT]) {
        return None;
    }
    let find = |s: &str| places_of(text, s);
    let r = request.to_lowercase().replace('\u{2019}', "'").replace(['\u{201C}', '\u{201D}'], "\"");
    let mut r = format!(" {} ", r.split_whitespace().collect::<Vec<_>>().join(" "));
    let pictures = r"(?:please |can you |could you )?";

    // Links: the words and the address.
    for (p, w, u) in [
        (r"^\W*(?:please )?(?:hyper)?link (?:the (?:words?|phrase) )?(.+?) to (https?://\S+|www\.\S+) $", 1, 2),
        (r"^\W*(?:please )?make (?:the (?:words?|phrase) )?(.+?) (?:a )?link to (https?://\S+|www\.\S+) $", 1, 2),
        (r"^\W*(?:please )?add (?:a )?link to (https?://\S+|www\.\S+) (?:on|to) (?:the (?:words?|phrase) )?(.+?) $", 2, 1),
    ] {
        if let Some(g) = take(&mut r, p) {
            let spots = find(g[w].trim_matches(['"', '\'']));
            // The address as it was typed: capitals matter after the computer's name.
            let low = g[u].trim_matches(['.', ',']);
            let typed = request.split_whitespace().map(|t| t.trim_matches(['.', ','])).find(|t| t.to_lowercase() == low).unwrap_or(low);
            return (!spots.is_empty()).then(|| PlainLook { calls: vec![Call::new("add_link", &[("url", typed)])], places: Some(spots), clear: false });
        }
    }
    // Pictures.
    if let Some(g) = take(&mut r, &format!(r"^\W*{pictures}(?:draw|sketch|doodle) (?:me )?(.+?)\W*$")).or_else(|| {
        take(&mut r, &format!(r"^\W*{pictures}(?:add|put|insert|make|include) (?:a |an )?(?:new |little |small |simple )?(?:drawing|picture|image|sketch|doodle|illustration) of (.+?)(?: (?:to|on|in|under) (?:it|this|the (?:tile|text|note)))?\W*$"))
    }) {
        if matches(&g[1], r"\b(and|then|bold|font)\b") {
            return None;
        }
        let subject = re(r" on (it|this)$").replace(&g[1], "").into_owned();
        return Some(PlainLook { calls: vec![Call::new("draw_picture", &[("subject", &subject)])], places: None, clear: false });
    }
    if take(&mut r, &format!(r"^\W*{pictures}(?:add|put|insert|include|attach) (?:the |my )?(?:last|latest|newest|most recent) (?:picture|image|photo|screenshot|snip)(?: (?:i |that i |i've |i just )?(?:copied|took|made))?(?: (?:to|on|in|under|below) (?:it|this|here|the (?:tile|text|note)))?\W*$")).is_some() {
        return Some(PlainLook { calls: vec![Call::new("insert_picture", &[("which", "last_copied")])], places: None, clear: false });
    }
    // "Change bold to italic" takes one off.
    if matches(&r, r"\b(bold|itali\w*|underlin\w*)\b.{0,12}\b(to|into)\b.{0,8}\b(bold|itali|underl|plain|normal)") {
        return None;
    }

    let mut calls: Vec<Call> = Vec::new();
    let mut places: Vec<Range<usize>> = Vec::new();
    let mut targets = 0;
    if let Some(g) = take(&mut r, "\"([^\"]+)\"") {
        let spots = find(&g[1]);
        if spots.is_empty() {
            return None;
        }
        places.extend(spots);
        targets += 1;
    }
    if take(&mut r, r"\b(?:remove|clear|strip|take off) (?:all |any )?(?:of )?(?:the |its )?formatting\b").is_some() {
        calls.push(Call::new("clear_formatting", &[]));
    }

    // Numbers, unless the text has the same words ("make 20 points bold").
    for p in [r"\b(\d+(?:\.\d+)?|single|double)[- ]?(?:line )?spac(?:e|ed|ing)\b", r"\bline spacing (?:of |to |at )?(\d+(?:\.\d+)?|single|double)\b"] {
        if let Some(g) = take(&mut r, p) {
            if !find(&g[0]).is_empty() {
                return None;
            }
            let n = match g[1].as_str() {
                "single" => "1",
                "double" => "2",
                n => n,
            };
            calls.push(Call::new("set_line_spacing", &[("multiple", n)]));
            break;
        }
    }
    for p in [r"\b(?:font |text )?size (?:of |to |at )?(\d+(?:\.\d+)?)(?: ?-?(?:pt|points?)\b)?", r"\b(\d+(?:\.\d+)?) ?-?(?:pt|points?)\b(?: size)?"] {
        if let Some(g) = take(&mut r, p) {
            if !find(g[0].trim()).is_empty() {
                return None;
            }
            calls.push(Call::new("set_size", &[("points", &g[1])]));
            break;
        }
    }
    if let Some(g) = take(&mut r, r"\b(bullet|number)(?:ed|s)?(?: ?points?)? list\b|\b(bullet)(?:s|ed)?(?: ?points?)?\b") {
        calls.push(Call::new("make_list", &[("kind", if g[1] == "number" { "numbered" } else { "bulleted" })]));
    }
    if take(&mut r, r"\b(?:a|as|into) (?:big |large )?(?:heading|headline)\b").is_some() {
        calls.push(Call::new("make_heading", &[]));
    }

    // Which part: a line or sentence by its place, the title, or everything.
    if let Some(g) = take(&mut r, r"\b(?:the )?(?:very )?(first|second|third|fourth|fifth|last|1st|2nd|3rd|4th|5th) (line|sentence|paragraph)\b") {
        let all = if g[2] == "sentence" { format::sentences(text) } else { format::lines(text) };
        let i = match g[1].as_str() {
            "last" => all.len().wrapping_sub(1),
            "first" | "1st" => 0,
            "second" | "2nd" => 1,
            "third" | "3rd" => 2,
            "fourth" | "4th" => 3,
            _ => 4,
        };
        if targets > 0 {
            return None;
        }
        places.push(all.get(i)?.clone());
        targets += 1;
    }
    if take(&mut r, r"\b(?:the |its )?(?:title|heading|headline)\b").is_some() {
        let all = format::lines(text);
        if all.len() < 2 || targets > 0 {
            return None;
        }
        places.push(all[0].clone());
        targets += 1;
    }
    let everything = take(&mut r, r"\b(?:all of (?:it|this|the text)|(?:the |this )?(?:whole|entire) (?:thing|text|note|message|tile)|everything|it all|all the text)\b").is_some();

    let highlight = take(&mut r, r"\bhighlight(?:ed)?\b").is_some();
    // The font, by name or by kind. A name that's also a word of the text is the word, unless the request says "font".
    let font = format::font_named(&r).filter(|f| matches(&r, r"\b(font|typeface)\b") || find(&format::short_name(f)).is_empty());
    if let Some(family) = font {
        let name = family.to_lowercase();
        let name = if r.contains(&name) { name } else { format::short_name(&family) };
        let x = regex::Regex::new(&format!(r"\b{}\b", regex::escape(&name))).ok()?;
        let at = x.find(&r)?.range();
        r.replace_range(at, &format!(" {CUT} "));
        calls.push(Call::new("set_font", &[("font", &family)]));
    } else if let Some(g) = take(&mut r, r"\b(typewriter|handwriting|handwritten|cursive|sans[- ]serif|serif|monospaced?|calligraphy|comic) (?:font|typeface|style|script)\b") {
        calls.push(Call::new("set_font", &[("font", &g[1])]));
    }

    // Words of the text, the longest run first; more of them only when they're listed ("bank and parcel").
    let lower = text.iter().collect::<String>().to_lowercase();
    let words = format!(" {} ", lower.split_whitespace().map(bare).collect::<Vec<_>>().join(" "));
    loop {
        let t: Vec<String> = r.split(' ').filter(|w| !w.is_empty()).map(String::from).collect();
        let mut best = 0..0;
        for i in 0..t.len() {
            if t[i].contains(CUT) {
                continue;
            }
            for j in (i + 1..=t.len()).rev() {
                if j - i <= best.len() {
                    break;
                }
                let (mut a, mut b) = (i, j);
                while a < b && filler(bare(&t[a])) {
                    a += 1;
                }
                while b > a && filler(bare(&t[b - 1])) {
                    b -= 1;
                }
                let run: Vec<&str> = t[a..b].iter().map(|w| bare(w)).collect();
                if run.len() > best.len()
                    && !t[a..b].iter().any(|w| w.contains([CUT, SPOT]))
                    && !run.contains(&"")
                    && !run.iter().all(|w| look_word(w) || filler(w))
                    && words.contains(&format!(" {} ", run.join(" ")))
                {
                    best = a..b;
                }
            }
        }
        if best.is_empty() {
            break;
        }
        let (before, after) = (t[..best.start].join(" "), t[best.end..].join(" "));
        let listed = matches(&before, "\u{2}(,| ,)?( and)?$")
            || matches(&after, "^(, |and )+\u{2}")
            || (t[best.end - 1].ends_with(',') && t.get(best.end).is_some_and(|w| w.starts_with(SPOT)));
        if targets > 0 && !listed {
            return None;
        }
        let run = t[best].iter().map(|w| bare(w)).collect::<Vec<_>>().join(" ");
        // "The names Priya and Tom" are two names, even where the text has "Priya and Tom".
        let spots: Vec<Range<usize>> = if matches(&r, r"\b(names|words)\b") { run.split(" and ").flat_map(find).collect() } else { find(&run) };
        if spots.is_empty() {
            return None;
        }
        places.extend(spots);
        targets += 1;
        r = format!(" {before} {SPOT} {after} ");
    }
    r = r.replace(SPOT, &CUT.to_string());
    if everything && targets > 0 {
        return None;
    }
    // "Make it Georgia, and the word Saturday bold" is two steps: Georgia is for everything.
    if targets > 0 && (!calls.is_empty() || matches(&r, r"\band\b|,")) && matches(request, r"^\W*(please )?(make|put|set|turn|change) (it|this)\b") {
        return None;
    }

    // Styles, alignment and colours.
    for (p, s) in [
        (r"\bbold(?:ed)?\b", "bold"),
        (r"\bitali(?:cs?|ci[sz]e[ds]?)\b", "italic"),
        (r"\bunderlin(?:e|ed|ing)\b", "underline"),
        (r"\b(?:strike ?through|struck through|(?:strike|cross|crossed|struck) (?:it |this )?out)\b", "strikethrough"),
    ] {
        if take(&mut r, p).is_some() {
            calls.push(Call::new("set_style", &[("style", s)]));
        }
    }
    let mut sides: Vec<String> = Vec::new();
    if take(&mut r, r"\bcent(?:er|re)(?:ed|d)?\b").is_some() {
        sides.push("center".into());
    }
    if let Some(g) = take(&mut r, r"\b(left|right)[- ]?align(?:ed)?\b").or_else(|| take(&mut r, "\\balign(?:ed)?(?: (?:it|this|\u{1}))?(?: to| on)?(?: the)? (left|right)\\b")) {
        sides.push(g[1].clone());
    }
    if take(&mut r, r"\bjustif(?:y|ied)\b").is_some() {
        sides.push("justified".into());
    }
    if sides.len() > 1 {
        return None;
    }
    if let Some(s) = sides.first() {
        calls.push(Call::new("set_alignment", &[("alignment", s)]));
        take(&mut r, r"\balign(?:ed)?\b");
    }
    let mut names: Vec<&str> = COLORS.iter().map(|c| c.0).collect();
    names.sort_by_key(|n| std::cmp::Reverse(n.len()));
    let names = names.iter().map(|n| n.replace(' ', "[- ]?")).collect::<Vec<_>>().join("|");
    if let Some(g) = take(&mut r, &format!(r"(?:\b(?:{names})\b|#(?:[0-9a-f]{{6}}|[0-9a-f]{{3}})\b)")) {
        calls.push(Call::new(if highlight { "set_highlight" } else { "set_color" }, &[("color", &g[0])]));
    } else if highlight {
        calls.push(Call::new("set_highlight", &[("color", "yellow")]));
    }

    // Anything left that isn't a small word: the model's job.
    let left = r.replace(CUT, " ");
    let mut left = left.split(|c: char| c.is_whitespace() || ",.!?;:&".contains(c)).filter(|w| !w.is_empty());
    if calls.is_empty() || !left.all(|w| filler(w) || (targets > 0 && ["name", "names"].contains(&w))) {
        return None;
    }
    let has = |n: &str| calls.iter().any(|c| c.name == n);
    if (has("clear_formatting") && (calls.len() > 1 || targets > 0)) || (targets > 0 && (has("make_list") || has("set_line_spacing"))) {
        return None;
    }
    Some(PlainLook { calls, places: (targets > 0).then_some(places), clear: targets > 0 || everything })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_style_stays_with_the_words_before_it() {
        let text: Vec<char> = "Meet at the harbour\non Saturday at nine".chars().collect();
        let s = |r: &str| steps(r, &text).unwrap_or_default();
        assert_eq!(s("make it Arial and bold, and highlight Saturday in yellow"), ["make it Arial and bold", "highlight Saturday in yellow"]);
        assert_eq!(s("make the first line bold and italic and Saturday red"), ["make the first line bold and italic", "Saturday red"]);
        // A verb starts something new.
        assert_eq!(s("make the first line bold and underline and highlight Saturday"), ["make the first line bold", "underline and highlight Saturday"]);
        assert_eq!(s("make it red, Saturday bold and underline nine"), ["make it red", "Saturday bold", "underline nine"]);
    }
}
