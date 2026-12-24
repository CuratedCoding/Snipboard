// SnipBoard: the Qt side of snipping (Mac: ScreenCaptureService, CaptureCoordinator.finish/captureFullScreen,
// OutputService.applyBorderIfNeeded).
//
// When a snip starts, every screen is grabbed once ("frozen", as the Mac and Windows do) and shown dimmed under the
// selection overlay. The chosen area is cut from that frozen picture at the screen's real pixel size. Pictures live
// in memory under short ids ("screen0", "doc3") and QML shows them as image://snip/<id>.
#include "snipboard/cpp/snip_helper.h"
#include "snipboard/src/qt_clipboard.cxx.h"

#include <QBuffer>
#include <QColor>
#include <QDesktopServices>
#include <QFileDialog>
#include <QGuiApplication>
#include <QHash>
#include <QImage>
#include <QLineEdit>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMutex>
#include <QPainter>
#include <QPainterPath>
#include <QPixmap>
#include <QQmlApplicationEngine>
#include <QQuickImageProvider>
#include <QScreen>
#include <QUrl>
#include <QWindow>

namespace snipboard {

namespace {

QMutex g_lock;
QHash<QString, QImage> g_images;
// Logical geometry of each grabbed screen (same order as the "screenN" pictures).
QList<QRect> g_screenRects;
int g_next = 1;

QString qs(rust::Str s) { return QString::fromUtf8(s.data(), static_cast<qsizetype>(s.size())); }

QImage image(const QString &id) {
    QMutexLocker l(&g_lock);
    return g_images.value(id);
}

QString store(const QImage &img) {
    QMutexLocker l(&g_lock);
    const QString id = QStringLiteral("doc%1").arg(g_next++);
    g_images.insert(id, img);
    return id;
}

rust::String rs(const QString &s) {
    const QByteArray u = s.toUtf8();
    return rust::String(u.constData(), static_cast<std::size_t>(u.size()));
}

class Provider : public QQuickImageProvider {
public:
    Provider() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override {
        QString key = id;
        const int q = key.indexOf(QLatin1Char('?'));
        if (q >= 0) key.truncate(q);
        QImage img = image(key);
        if (size) *size = img.size();
        if (!img.isNull() && requested.isValid() && requested.width() > 0 && requested.height() > 0)
            return img.scaled(requested, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        return img;
    }
};

// The Mac's quick-markup ink (InkStroke drawn with AnnotationRenderer.smoothPath): red, 4 points wide, round caps.
void drawInk(QPainter &p, const QJsonArray &strokes, double scale, QPointF offset) {
    QPen pen(QColor(0xE8, 0x11, 0x23), 4 * scale, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin);
    p.setPen(pen);
    p.setBrush(Qt::NoBrush);
    for (const QJsonValue &sv : strokes) {
        const QJsonArray a = sv.toArray();
        QList<QPointF> pts;
        for (int i = 0; i + 1 < a.size(); i += 2) pts.append(QPointF(a[i].toDouble() * scale, a[i + 1].toDouble() * scale) - offset);
        if (pts.isEmpty()) continue;
        QPainterPath path(pts[0]);
        if (pts.size() == 1) path.lineTo(pts[0] + QPointF(0.01, 0));
        for (int i = 1; i < pts.size(); ++i) path.quadTo(pts[i - 1], (pts[i - 1] + pts[i]) / 2);
        if (pts.size() > 1) path.lineTo(pts.last());
        p.drawPath(path);
    }
}

} // namespace

void snip_register(QQmlApplicationEngine &engine) { engine.addImageProvider(QStringLiteral("snip"), new Provider); }

rust::Vec<SnipScreen> snip_grab() {
    rust::Vec<SnipScreen> out;
    QList<QRect> rects;
    QHash<QString, QImage> shots;
    const QList<QScreen *> screens = QGuiApplication::screens();
    for (int i = 0; i < screens.size(); ++i) {
        QScreen *s = screens[i];
        const QRect g = s->geometry();
        // On X11 this reads the screen's part of the root window: what's on the screen right now.
        QImage img = s->grabWindow(0).toImage().convertToFormat(QImage::Format_ARGB32_Premultiplied);
        if (img.isNull()) continue;
        img.setDevicePixelRatio(1);
        shots.insert(QStringLiteral("screen%1").arg(out.size()), img);
        rects.append(g);
        out.push_back(SnipScreen{static_cast<std::int32_t>(out.size()), g.x(), g.y(), g.width(), g.height(), img.width(), img.height(),
                                 rs(s->name())});
    }
    QMutexLocker l(&g_lock);
    for (auto it = g_images.begin(); it != g_images.end();) {
        if (it.key().startsWith(QLatin1String("screen"))) it = g_images.erase(it);
        else ++it;
    }
    for (auto it = shots.cbegin(); it != shots.cend(); ++it) g_images.insert(it.key(), it.value());
    g_screenRects = rects;
    return out;
}

void snip_drop_screens() {
    QMutexLocker l(&g_lock);
    for (auto it = g_images.begin(); it != g_images.end();) {
        if (it.key().startsWith(QLatin1String("screen"))) it = g_images.erase(it);
        else ++it;
    }
}

void snip_drop(rust::Str id) {
    QMutexLocker l(&g_lock);
    g_images.remove(qs(id));
}

static double screenScale(int screen, const QImage &img) {
    QMutexLocker l(&g_lock);
    if (screen < 0 || screen >= g_screenRects.size() || g_screenRects[screen].width() <= 0) return 1.0;
    return double(img.width()) / g_screenRects[screen].width();
}

rust::String snip_pixel(std::int32_t screen, double x, double y) {
    const QImage img = image(QStringLiteral("screen%1").arg(screen));
    if (img.isNull()) return rust::String();
    const double s = screenScale(screen, img);
    const int px = int(x * s), py = int(y * s);
    if (px < 0 || py < 0 || px >= img.width() || py >= img.height()) return rust::String();
    const QColor c = img.pixelColor(px, py);
    return rs(QStringLiteral("#%1%2%3")
                  .arg(c.red(), 2, 16, QLatin1Char('0'))
                  .arg(c.green(), 2, 16, QLatin1Char('0'))
                  .arg(c.blue(), 2, 16, QLatin1Char('0'))
                  .toUpper());
}

// A rectangle on one screen, in that screen's own logical coordinates (top-left 0,0). `mask` is a freeform outline
// as a JSON list [x, y, x, y, …] (outside it becomes transparent); `ink` is quick-markup strokes [[x, y, …], …].
rust::String snip_region(std::int32_t screen, double x, double y, double w, double h, rust::Str mask, rust::Str ink) {
    const QImage img = image(QStringLiteral("screen%1").arg(screen));
    if (img.isNull()) return rust::String();
    const double s = screenScale(screen, img);
    const QRect r = QRect(qRound(x * s), qRound(y * s), qRound(w * s), qRound(h * s)).intersected(img.rect());
    if (r.width() < 1 || r.height() < 1) return rust::String();
    QImage out = img.copy(r);
    const QJsonArray strokes = QJsonDocument::fromJson(QByteArray(ink.data(), static_cast<qsizetype>(ink.size()))).array();
    if (!strokes.isEmpty()) {
        QPainter p(&out);
        p.setRenderHint(QPainter::Antialiasing);
        drawInk(p, strokes, s, QPointF(r.topLeft()));
    }
    const QJsonArray outline = QJsonDocument::fromJson(QByteArray(mask.data(), static_cast<qsizetype>(mask.size()))).array();
    if (outline.size() >= 6) {
        QPolygonF poly;
        for (int i = 0; i + 1 < outline.size(); i += 2)
            poly << QPointF(outline[i].toDouble() * s - r.x(), outline[i + 1].toDouble() * s - r.y());
        QPainterPath path;
        path.addPolygon(poly);
        path.closeSubpath();
        QImage masked(out.size(), QImage::Format_ARGB32_Premultiplied);
        masked.fill(Qt::transparent);
        QPainter p(&masked);
        p.setRenderHint(QPainter::Antialiasing);
        p.setClipPath(path);
        p.drawImage(0, 0, out);
        p.end();
        out = masked;
    }
    return rs(store(out));
}

// Full screen: every screen in one picture, laid out as they're arranged, at the sharpest screen's scale.
rust::String snip_full() {
    QList<QRect> rects;
    QList<QImage> imgs;
    {
        QMutexLocker l(&g_lock);
        rects = g_screenRects;
        for (int i = 0; i < rects.size(); ++i) imgs.append(g_images.value(QStringLiteral("screen%1").arg(i)));
    }
    if (rects.isEmpty()) return rust::String();
    QRect all;
    double scale = 1;
    for (int i = 0; i < rects.size(); ++i) {
        all = all.united(rects[i]);
        if (rects[i].width() > 0 && !imgs[i].isNull()) scale = qMax(scale, double(imgs[i].width()) / rects[i].width());
    }
    QImage out(qRound(all.width() * scale), qRound(all.height() * scale), QImage::Format_ARGB32_Premultiplied);
    out.fill(Qt::black);
    QPainter p(&out);
    p.setRenderHint(QPainter::SmoothPixmapTransform);
    for (int i = 0; i < rects.size(); ++i) {
        if (imgs[i].isNull()) continue;
        const QRectF dst((rects[i].x() - all.x()) * scale, (rects[i].y() - all.y()) * scale, rects[i].width() * scale,
                         rects[i].height() * scale);
        p.drawImage(dst, imgs[i]);
    }
    p.end();
    return rs(store(out));
}

// "Add border to each screenshot": a line of `px` pixels around the edge, drawn over the picture.
bool snip_border(rust::Str id, std::uint32_t px, rust::Str color) {
    const QString key = qs(id);
    QImage img = image(key);
    if (img.isNull() || px == 0) return false;
    const int t = int(px);
    QPainter p(&img);
    const QColor c(qs(color));
    p.fillRect(0, 0, img.width(), t, c);
    p.fillRect(0, img.height() - t, img.width(), t, c);
    p.fillRect(0, 0, t, img.height(), c);
    p.fillRect(img.width() - t, 0, t, img.height(), c);
    p.end();
    QMutexLocker l(&g_lock);
    g_images.insert(key, img);
    return true;
}

bool snip_png(rust::Str id, ReadBuf &out) {
    const QImage img = image(qs(id));
    if (img.isNull()) return false;
    QByteArray png;
    QBuffer b(&png);
    b.open(QIODevice::WriteOnly);
    if (!img.save(&b, "PNG")) return false;
    out.add(rust::Str("image/png"),
            rust::Slice<const std::uint8_t>(reinterpret_cast<const std::uint8_t *>(png.constData()), static_cast<std::size_t>(png.size())));
    return true;
}

bool snip_save(rust::Str id, rust::Str path) {
    const QImage img = image(qs(id));
    return !img.isNull() && img.save(qs(path));
}

rust::String snip_load_file(rust::Str path) {
    QImage img(qs(path));
    if (img.isNull()) return rust::String();
    return rs(store(img.convertToFormat(QImage::Format_ARGB32_Premultiplied)));
}

bool snip_put_png(rust::Str name, rust::Slice<const std::uint8_t> png) {
    QImage img;
    if (!img.loadFromData(png.data(), static_cast<int>(png.size()))) return false;
    QMutexLocker l(&g_lock);
    g_images.insert(qs(name), img);
    return true;
}

rust::String snip_load_png(rust::Slice<const std::uint8_t> png) {
    QImage img;
    if (!img.loadFromData(png.data(), static_cast<int>(png.size()))) return rust::String();
    return rs(store(img.convertToFormat(QImage::Format_ARGB32_Premultiplied)));
}

ImageSize snip_size(rust::Str id) {
    const QImage img = image(qs(id));
    return ImageSize{!img.isNull(), static_cast<std::uint32_t>(img.width()), static_cast<std::uint32_t>(img.height())};
}
// The picture's pixels for the text reader: blue, green, red, one byte each, rows top to bottom, see-through parts
// on white.
ImageSize snip_bgr(rust::Str id, ReadBuf &out) {
    const QImage src = image(qs(id));
    if (src.isNull()) return ImageSize{false, 0, 0};
    QImage flat(src.size(), QImage::Format_RGB32);
    flat.fill(Qt::white);
    {
        QPainter p(&flat);
        p.drawImage(0, 0, src);
    }
    const QImage bgr = flat.convertToFormat(QImage::Format_BGR888);
    QByteArray b;
    b.reserve(qsizetype(bgr.width()) * 3 * bgr.height());
    for (int y = 0; y < bgr.height(); ++y) b.append(reinterpret_cast<const char *>(bgr.constScanLine(y)), qsizetype(bgr.width()) * 3);
    out.add(rust::Str("bgr"), rust::Slice<const std::uint8_t>(reinterpret_cast<const std::uint8_t *>(b.constData()), static_cast<std::size_t>(b.size())));
    return ImageSize{true, static_cast<std::uint32_t>(bgr.width()), static_cast<std::uint32_t>(bgr.height())};
}


// Readies a picture for Tesseract (Mac: OCREngine upscales before Vision reads it): flattened onto white, grey,
// light text on a dark background turned into dark on light, enlarged smoothly by `scale`, with a white margin so
// letters at the edge are still read. Saved as PNG at `path`.
bool snip_ocr_prepare(rust::Slice<const std::uint8_t> bgr, std::uint32_t width, std::uint32_t height, double scale, rust::Str path) {
    if (width == 0 || height == 0 || bgr.size() != std::size_t(width) * height * 3) return false;
    const QImage src(bgr.data(), int(width), int(height), qsizetype(width) * 3, QImage::Format_BGR888);
    QImage grey = src.convertToFormat(QImage::Format_Grayscale8);
    qint64 sum = 0;
    for (int y = 0; y < grey.height(); ++y) {
        const uchar *row = grey.constScanLine(y);
        for (int x = 0; x < grey.width(); ++x) sum += row[x];
    }
    const qint64 n = qint64(grey.width()) * grey.height();
    if (n > 0 && sum / n < 128) grey.invertPixels();
    if (scale > 1.0)
        grey = grey.scaled(qRound(grey.width() * scale), qRound(grey.height() * scale), Qt::IgnoreAspectRatio,
                           Qt::SmoothTransformation);
    const int margin = 20;
    QImage out(grey.width() + 2 * margin, grey.height() + 2 * margin, QImage::Format_Grayscale8);
    out.fill(255);
    {
        QPainter p(&out);
        p.drawImage(margin, margin, grey);
    }
    return out.save(qs(path), "PNG");
}

// The snip overlay is a window the window manager doesn't manage (so it covers panels and appears instantly); it
// takes the keyboard this way so Esc works. Fails while another program holds the keyboard (QML retries).
bool grab_keyboard(rust::Str title) {
    const QString t = qs(title);
    for (QWindow *w : QGuiApplication::topLevelWindows()) {
        if (w->title() == t && w->isVisible()) return w->setKeyboardGrabEnabled(true);
    }
    return false;
}

void release_keyboard(rust::Str title) {
    const QString t = qs(title);
    for (QWindow *w : QGuiApplication::topLevelWindows()) {
        if (w->title() == t) w->setKeyboardGrabEnabled(false);
    }
}

// QML's FolderDialog can't be used for this: in KDE it's a tree of folders that can't open in a hidden folder (it
// starts in the home folder instead), and outside KDE its Open button stays grey in a folder without folders in it.
// So a hidden start folder, such as SnipBoard's own models folder, gets Qt's own dialog, and others the desktop's.
void pick_folder(std::uint32_t id, rust::Str title, rust::Str start) {
    auto *d = new QFileDialog(nullptr, QString::fromUtf8(title.data(), title.size()));
    d->setAttribute(Qt::WA_DeleteOnClose);
    d->setFileMode(QFileDialog::Directory);
    const QString dir = QString::fromUtf8(start.data(), start.size());
    d->setOption(QFileDialog::ShowDirsOnly, false);
    d->setOption(QFileDialog::DontUseNativeDialog, dir.contains(QLatin1String("/.")));
    d->setSupportedSchemes({QStringLiteral("file")});
    d->setLabelText(QFileDialog::Accept, QStringLiteral("Choose"));
    if (auto *name = d->findChild<QLineEdit *>(QStringLiteral("fileNameEdit"))) {   // (Qt's own dialog)
        d->setLabelText(QFileDialog::FileName, QStringLiteral("Folder:"));
        name->setPlaceholderText(QStringLiteral("The folder shown above"));
    }
    d->setDirectory(dir);
    d->setWindowModality(Qt::ApplicationModal);
    QObject::connect(d, &QDialog::finished, d, [d, id](int result) {
        const QStringList files = d->selectedFiles();
        const std::string path = result == QDialog::Accepted && !files.isEmpty() ? files.first().toStdString() : std::string();
        folder_picked(id, path);
    });
    QWindow *owner = QGuiApplication::focusWindow();
    d->winId();
    if (owner && d->windowHandle()) d->windowHandle()->setTransientParent(owner);
    d->open();
}

void open_url(rust::Str url) { QDesktopServices::openUrl(QUrl(qs(url))); }

} // namespace snipboard
