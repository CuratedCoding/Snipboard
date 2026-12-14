//! Where the floating panel opens (Mac: ClipPanelPositioner). In priority order:
//! A. just right of the window you were using (8 px gap, top-aligned), when it fits on that screen;
//! B. over a full-screen app, near the bottom-right corner of its screen;
//! C. otherwise next to the mouse pointer (right of it when it fits).
//! Coordinates are top-left based, in Qt's logical pixels.

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn right(&self) -> f64 {
        self.x + self.w
    }
    pub fn bottom(&self) -> f64 {
        self.y + self.h
    }
    fn intersection_area(&self, o: &Rect) -> f64 {
        let w = (self.right().min(o.right()) - self.x.max(o.x)).max(0.0);
        let h = (self.bottom().min(o.bottom()) - self.y.max(o.y)).max(0.0);
        w * h
    }
    fn contains(&self, px: f64, py: f64) -> bool {
        px >= self.x && px < self.right() && py >= self.y && py < self.bottom()
    }
    pub fn contains_rect(&self, o: &Rect) -> bool {
        o.x >= self.x - 0.01 && o.y >= self.y - 0.01 && o.right() <= self.right() + 0.01 && o.bottom() <= self.bottom() + 0.01
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Screen {
    pub full: Rect,
    pub available: Rect,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Placement {
    BesideWindow,
    FullScreen,
    NearMouse,
}

impl Placement {
    pub fn name(self) -> &'static str {
        match self {
            Placement::BesideWindow => "besideWindow",
            Placement::FullScreen => "fullScreen",
            Placement::NearMouse => "nearMouse",
        }
    }
}

pub fn frame(w: f64, h: f64, window: Option<Rect>, mouse: (f64, f64), screens: &[Screen]) -> (Rect, Placement) {
    if let Some(win) = window {
        let best = screens
            .iter()
            .max_by(|a, b| a.full.intersection_area(&win).total_cmp(&b.full.intersection_area(&win)));
        if let Some(s) = best.filter(|s| s.full.intersection_area(&win) > 0.0) {
            let (sf, vf) = (s.full, s.available);
            let full_screen = (win.x - sf.x).abs() < 2.0
                && (win.right() - sf.right()).abs() < 2.0
                && (win.y - sf.y).abs() < 2.0
                && win.h >= sf.h - 2.0;
            if full_screen {
                let ph = h.min(sf.h - 48.0);
                return (Rect { x: sf.right() - w - 16.0, y: sf.bottom() - ph - 16.0, w, h: ph }, Placement::FullScreen);
            }
            let x = win.right() + 8.0;
            if x + w <= vf.right() - 4.0 {
                let ph = h.min(vf.h - 8.0);
                let top = win.y.max(vf.y + 4.0);
                let y = top.min(vf.bottom() - 4.0 - ph);
                return (Rect { x, y, w, h: ph }, Placement::BesideWindow);
            }
        }
    }
    let s = screens
        .iter()
        .find(|s| s.full.contains(mouse.0, mouse.1))
        .or_else(|| screens.first())
        .copied()
        .unwrap_or(Screen { full: Rect { x: 0.0, y: 0.0, w: 1280.0, h: 800.0 }, available: Rect { x: 0.0, y: 0.0, w: 1280.0, h: 800.0 } });
    let vf = s.available;
    let ph = h.min(vf.h - 8.0);
    let mut x = mouse.0 + 16.0;
    if x + w > vf.right() - 4.0 {
        x = mouse.0 - 16.0 - w;
    }
    x = x.min(vf.right() - w - 4.0).max(vf.x + 4.0);
    let y = (mouse.1 - 24.0).min(vf.bottom() - ph - 4.0).max(vf.y + 4.0);
    (Rect { x, y, w, h: ph }, Placement::NearMouse)
}

#[cfg(test)]
mod tests {
    //! The Mac app's panel-placement self-test, ported to top-left coordinates.
    use super::*;

    fn screen() -> Screen {
        Screen { full: Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1080.0 }, available: Rect { x: 0.0, y: 0.0, w: 1920.0, h: 1036.0 } }
    }

    #[test]
    fn placement_rules_from_the_mac() {
        let s = [screen()];
        let vf = s[0].available;
        let win = Rect { x: 200.0, y: 150.0, w: 900.0, h: 600.0 };
        let (r1, p1) = frame(360.0, 496.0, Some(win), (500.0, 500.0), &s);
        assert!(p1 == Placement::BesideWindow && r1.x == win.right() + 8.0 && r1.y == win.y, "A: beside the window, 8 px gap, top-aligned");
        let wide = Rect { x: 100.0, y: 100.0, w: 1700.0, h: 800.0 };
        let (r2, p2) = frame(360.0, 496.0, Some(wide), (900.0, 400.0), &s);
        assert!(p2 == Placement::NearMouse && vf.contains_rect(&r2), "C: no room beside it, opens by the mouse");
        let fs = s[0].full;
        let (r3, p3) = frame(360.0, 496.0, Some(fs), (900.0, 400.0), &s);
        assert!(p3 == Placement::FullScreen && (r3.right() - (fs.right() - 16.0)).abs() < 0.5 && (r3.bottom() - (fs.bottom() - 16.0)).abs() < 0.5, "B: full-screen app, bottom-right");
        let (r4, p4) = frame(360.0, 496.0, None, (1915.0, 1075.0), &s);
        assert!(p4 == Placement::NearMouse && vf.contains_rect(&r4), "C: mouse in a corner, panel stays on screen");
        let (r5, _) = frame(360.0, 3000.0, None, (500.0, 500.0), &s);
        assert!(vf.contains_rect(&r5), "a panel taller than the screen is shortened to fit");
    }
}
