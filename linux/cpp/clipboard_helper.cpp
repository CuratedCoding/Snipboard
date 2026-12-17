// SnipBoard: the Qt side of the clipboard engine.
// Text and HTML are stored as UTF-8 under "text/plain;charset=utf-8" and "text/html".
// Images are stored as PNG. Other formats keep their bytes as the copying app gave them.
#include "snipboard/cpp/clipboard_helper.h"
#include "snipboard/src/qt_clipboard.cxx.h"

#include <QAction>
#include <QApplication>
#include <QBuffer>
#include <QKeySequence>
#include <QMenu>
#include <QSessionManager>
#include <QSystemTrayIcon>
#include <QCursor>
#include <QFont>
#include <QIcon>
#include <QLinearGradient>
#include <QMimeDatabase>
#include <QPainter>
#include <QPainterPath>
#include <QPixmap>
#include <QScreen>
#include <QWindow>
#include <QQuickWindow>
#include <QByteArray>
#include <QClipboard>
#include <QGuiApplication>
#include <QImage>
#include <QMimeData>
#include <QStringList>

namespace snipboard {

static QClipboard *board() { return QGuiApplication::clipboard(); }

static rust::Slice<const std::uint8_t> bytes(const QByteArray &d) {
    return rust::Slice<const std::uint8_t>(reinterpret_cast<const std::uint8_t *>(d.constData()),
                                           static_cast<std::size_t>(d.size()));
}

static QByteArray toPng(const QImage &img) {
    QByteArray png;
    QBuffer b(&png);
    b.open(QIODevice::WriteOnly);
    img.save(&b, "PNG");
    return png;
}

// SnipBoard uses QApplication (not just QGuiApplication) because the tray icon (QSystemTrayIcon) and its menu
// are Qt Widgets. On KDE they go over D-Bus (StatusNotifierItem), so Plasma draws them natively.
static QApplication *g_app = nullptr;

void app_create() {
    static int argc = 1;
    static char name[] = "snipboard";
    static char *argv[] = {name, nullptr};
    // The same Qt Quick Controls style as before, whatever the desktop would pick for widget apps.
    if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE")) qputenv("QT_QUICK_CONTROLS_STYLE", "Fusion");
    g_app = new QApplication(argc, argv);
    // Closing Settings (or hiding the panel) leaves SnipBoard running in the tray.
    QGuiApplication::setQuitOnLastWindowClosed(false);
    // SnipBoard starts from its autostart entry; KDE's session restore would start a second copy at login.
    auto never = [](QSessionManager &m) { m.setRestartHint(QSessionManager::RestartNever); };
    QObject::connect(g_app, &QGuiApplication::commitDataRequest, g_app, never);
    QObject::connect(g_app, &QGuiApplication::saveStateRequest, g_app, never);
}

int app_exec() { return g_app ? g_app->exec() : 1; }

static QSystemTrayIcon *g_tray = nullptr;
static QAction *g_clipAction = nullptr;
static QAction *g_snipAction = nullptr;
static QAction *g_textAction = nullptr;
static QIcon g_trayIcon;

void tray_icon_add(rust::Slice<const std::uint8_t> png) {
    QPixmap p;
    if (p.loadFromData(png.data(), static_cast<uint>(png.size()), "PNG")) g_trayIcon.addPixmap(p);
}

// The tray icon: a click opens the Snipper Interface; the menu has New snip, Text extractor, Clipboard history,
// Settings and Quit.
bool tray_start(rust::Str clipboard_shortcut, rust::Str snip_shortcut, rust::Str text_shortcut) {
    if (g_tray) return true;
    if (!QSystemTrayIcon::isSystemTrayAvailable()) return false;
    g_tray = new QSystemTrayIcon(g_trayIcon, g_app);
    g_tray->setToolTip(QStringLiteral("SnipBoard"));
    auto *menu = new QMenu();
    g_snipAction = menu->addAction(QIcon::fromTheme(QStringLiteral("edit-select")), QStringLiteral("New snip"),
                                   [] { tray_action("snip"); });
    g_snipAction->setShortcutVisibleInContextMenu(true);
    g_textAction = menu->addAction(QIcon::fromTheme(QStringLiteral("insert-text")), QStringLiteral("Text extractor"),
                                   [] { tray_action("text"); });
    g_textAction->setShortcutVisibleInContextMenu(true);
    g_clipAction = menu->addAction(QIcon::fromTheme(QStringLiteral("edit-paste")), QStringLiteral("Clipboard history"),
                                   [] { tray_action("clipboard"); });
    g_clipAction->setShortcutVisibleInContextMenu(true);
    tray_set_shortcut(rust::Str("clipboard"), clipboard_shortcut);
    tray_set_shortcut(rust::Str("snip"), snip_shortcut);
    tray_set_shortcut(rust::Str("textExtractor"), text_shortcut);
    menu->addAction(QIcon::fromTheme(QStringLiteral("snipboard")), QStringLiteral("Open SnipBoard"), [] { tray_action("main"); });
    menu->addSeparator();
    menu->addAction(QIcon::fromTheme(QStringLiteral("configure")), QStringLiteral("Settings"), [] { tray_action("settings"); });
    menu->addSeparator();
    menu->addAction(QIcon::fromTheme(QStringLiteral("application-exit")), QStringLiteral("Quit SnipBoard"),
                    [] { tray_action("quit"); });
    g_tray->setContextMenu(menu);
    QObject::connect(g_tray, &QSystemTrayIcon::activated, g_tray, [](QSystemTrayIcon::ActivationReason r) {
        if (r == QSystemTrayIcon::Trigger) tray_action("main");
    });
    g_tray->show();
    return true;
}

void tray_set_shortcut(rust::Str id, rust::Str shortcut) {
    const QKeySequence k = QKeySequence::fromString(QString::fromUtf8(shortcut.data(), static_cast<int>(shortcut.size())));
    const std::string which(id.data(), id.size());
    if (which == "clipboard" && g_clipAction) g_clipAction->setShortcut(k);
    if (which == "snip" && g_snipAction) g_snipAction->setShortcut(k);
    if (which == "textExtractor" && g_textAction) g_textAction->setShortcut(k);
}

rust::String qt_version() { return rust::String(qVersion()); }

void copy_text(rust::Str text) {
    board()->setText(QString::fromUtf8(text.data(), static_cast<int>(text.size())));
}

void app_setup() {
    QGuiApplication::setApplicationName(QStringLiteral("SnipBoard"));
    QGuiApplication::setOrganizationName(QStringLiteral("SnipBoard"));
    QGuiApplication::setDesktopFileName(QStringLiteral("snipboard"));
    // The panel is see-through at its rounded corners and lets KWin blur what's behind it.
    QQuickWindow::setDefaultAlphaBuffer(true);
}

void start_clipboard_watch() {
    QObject::connect(board(), &QClipboard::dataChanged, board(), [] { clipboard_changed(); });
}

bool clipboard_owned() { return board()->ownsClipboard(); }

rust::Vec<rust::String> clipboard_formats() {
    rust::Vec<rust::String> out;
    const QMimeData *m = board()->mimeData(QClipboard::Clipboard);
    if (!m) return out;
    for (const QString &f : m->formats()) {
        const QByteArray u = f.toUtf8();
        out.push_back(rust::String(u.constData(), static_cast<std::size_t>(u.size())));
    }
    return out;
}

bool read_clipboard(ReadBuf &buf, std::size_t max_bytes) {
    const QMimeData *m = board()->mimeData(QClipboard::Clipboard);
    if (!m) return false;
    std::size_t total = 0;
    auto add = [&](const char *fmt, const QByteArray &d) -> bool {
        if (d.isEmpty()) return true;
        total += static_cast<std::size_t>(d.size());
        if (total > max_bytes) return false;
        buf.add(rust::Str(fmt), bytes(d));
        return true;
    };
    const QStringList fmts = m->formats();
    for (const char *f : {"text/uri-list", "x-special/gnome-copied-files", "application/x-kde-cutselection",
                          "text/x-moz-url"}) {
        if (fmts.contains(QLatin1String(f)) && !add(f, m->data(QLatin1String(f)))) return false;
    }
    if (m->hasText() && !add("text/plain;charset=utf-8", m->text().toUtf8())) return false;
    if (m->hasHtml() && !add("text/html", m->html().toUtf8())) return false;
    for (const char *f : {"text/rtf", "application/rtf", "text/richtext"}) {
        if (fmts.contains(QLatin1String(f)) && !add(f, m->data(QLatin1String(f)))) return false;
    }
    if (fmts.contains(QLatin1String("image/png"))) {
        if (!add("image/png", m->data(QStringLiteral("image/png")))) return false;
    } else if (m->hasImage()) {
        const QImage img = qvariant_cast<QImage>(m->imageData());
        if (!img.isNull() && !add("image/png", toPng(img))) return false;
    }
    return true;
}

bool write_clipboard(rust::Slice<const MimeEntry> entries) {
    auto *m = new QMimeData;
    for (const MimeEntry &e : entries) {
        const QString f = QString::fromUtf8(e.format.data(), static_cast<qsizetype>(e.format.size()));
        const QByteArray d(reinterpret_cast<const char *>(e.data.data()), static_cast<qsizetype>(e.data.size()));
        if (f == QLatin1String("text/plain;charset=utf-8")) {
            m->setText(QString::fromUtf8(d));
        } else if (f == QLatin1String("text/html")) {
            m->setHtml(QString::fromUtf8(d));
        } else if (f == QLatin1String("image/png")) {
            QImage img;
            if (img.loadFromData(d, "PNG")) m->setImageData(img);
            m->setData(f, d);
        } else {
            m->setData(f, d);
        }
    }
    if (m->formats().isEmpty()) {
        delete m;
        return false;
    }
    board()->setMimeData(m, QClipboard::Clipboard);
    return true;
}

ImageSize image_info(rust::Slice<const std::uint8_t> data, std::uint32_t max_pixels, ReadBuf &thumb) {
    ImageSize s{false, 0, 0};
    QImage img;
    const QByteArray d = QByteArray::fromRawData(reinterpret_cast<const char *>(data.data()),
                                                 static_cast<qsizetype>(data.size()));
    if (!img.loadFromData(d)) return s;
    s.ok = true;
    s.width = static_cast<std::uint32_t>(img.width());
    s.height = static_cast<std::uint32_t>(img.height());
    const int max = static_cast<int>(max_pixels);
    const QImage t = (img.width() > max || img.height() > max)
                         ? img.scaled(max, max, Qt::KeepAspectRatio, Qt::SmoothTransformation)
                         : img;
    thumb.add(rust::Str("image/png"), bytes(toPng(t)));
    return s;
}

rust::Vec<ScreenGeom> screens() {
    rust::Vec<ScreenGeom> out;
    for (QScreen *s : QGuiApplication::screens()) {
        const QRect f = s->geometry(), a = s->availableGeometry();
        out.push_back(ScreenGeom{f.x(), f.y(), f.width(), f.height(), a.x(), a.y(), a.width(), a.height()});
    }
    return out;
}

Point2 cursor_pos() {
    const QPoint p = QCursor::pos();
    return Point2{p.x(), p.y()};
}

double device_pixel_ratio() {
    QScreen *s = QGuiApplication::primaryScreen();
    return s ? s->devicePixelRatio() : 1.0;
}

// The window with this title; with several (Snipper Interface windows are all "SnipBoard"), the active one.
std::uint64_t window_id(rust::Str title) {
    const QString t = QString::fromUtf8(title.data(), static_cast<qsizetype>(title.size()));
    QWindow *found = nullptr;
    for (QWindow *w : QGuiApplication::topLevelWindows()) {
        if (w->title() != t) continue;
        if (w->isActive()) return static_cast<std::uint64_t>(w->winId());
        if (!found) found = w;
    }
    return found ? static_cast<std::uint64_t>(found->winId()) : 0;
}

void app_quit() { QGuiApplication::quit(); }

bool file_icon_png(rust::Str path, bool multiple, std::uint32_t size, ReadBuf &out) {
    QMimeDatabase db;
    const QString p = QString::fromUtf8(path.data(), static_cast<qsizetype>(path.size()));
    const QMimeType mt = multiple ? db.mimeTypeForName(QStringLiteral("inode/directory")) : db.mimeTypeForFile(p);
    QIcon icon = QIcon::fromTheme(mt.iconName());
    if (icon.isNull()) icon = QIcon::fromTheme(mt.genericIconName());
    if (icon.isNull()) icon = QIcon::fromTheme(multiple ? QStringLiteral("folder") : QStringLiteral("text-x-generic"));
    if (icon.isNull()) return false;
    const QImage img = icon.pixmap(static_cast<int>(size), static_cast<int>(size)).toImage();
    if (img.isNull()) return false;
    out.add(rust::Str("image/png"), bytes(toPng(img)));
    return true;
}

// The Mac screenshot mode's sample picture: a code card on a blue gradient.
void sample_image_png(ReadBuf &out) {
    // The README pictures (tools/shots.sh) bring their own sample picture.
    QImage own(qEnvironmentVariable("SNIPBOARD_SHOWCASE"));
    if (!own.isNull()) {
        out.add(rust::Str("image/png"), bytes(toPng(own)));
        return;
    }
    QImage img(1200, 760, QImage::Format_ARGB32_Premultiplied);
    QPainter p(&img);
    p.setRenderHint(QPainter::Antialiasing);
    QLinearGradient g(0, 760, 0, 0);
    g.setColorAt(0, QColor(0x5B, 0x8D, 0xB8));
    g.setColorAt(1, QColor(0xB9, 0xD3, 0xE6));
    p.fillRect(img.rect(), g);
    QPainterPath card;
    card.addRoundedRect(QRectF(120, 90, 960, 580), 16, 16);
    p.fillPath(card, Qt::white);
    p.fillRect(QRectF(120, 106, 960, 48), QColor(0xF3, 0xF3, 0xF3));
    QFont mono(QStringLiteral("monospace"));
    mono.setStyleHint(QFont::Monospace);
    mono.setPixelSize(28);
    p.setFont(mono);
    p.setPen(QColor(0x1A, 0x1A, 0x1A));
    const char *code[] = {"func greet(name: String) -> String {", "    return \"Hello, \\(name)!\"", "}", "",
                          "let path = \"/Users/demo/Documents/report-2026.txt\""};
    for (int i = 0; i < 5; ++i) p.drawText(QPointF(168, 218 + i * 44), QString::fromUtf8(code[i]));
    p.end();
    out.add(rust::Str("image/png"), bytes(toPng(img)));
}

} // namespace snipboard
