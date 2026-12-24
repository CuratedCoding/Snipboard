// SnipBoard: fonts, formatted text and pictures for the AI box's writing tools (src/format.rs).
#include "snipboard/cpp/format_helper.h"
#include "snipboard/src/qt_clipboard.cxx.h"

#include <QBuffer>
#include <QFontDatabase>
#include <QImage>
#include <QImageReader>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QTextBlock>
#include <QTextDocument>
#include <QTextFragment>
#include <QTextList>

namespace snipboard {

namespace {

QString qs(rust::Str s) { return QString::fromUtf8(s.data(), static_cast<qsizetype>(s.size())); }

// A copied web page may name pictures and style sheets: nothing is ever loaded for it.
class Page : public QTextDocument {
protected:
    QVariant loadResource(int, const QUrl &) override { return QVariant(); }
};

bool add_png(const QImage &img, ReadBuf &out) {
    QByteArray png;
    QBuffer b(&png);
    b.open(QIODevice::WriteOnly);
    if (!img.save(&b, "PNG")) return false;
    out.add(rust::Str("image/png"), rust::Slice<const std::uint8_t>(reinterpret_cast<const std::uint8_t *>(png.constData()), static_cast<std::size_t>(png.size())));
    return true;
}

QJsonObject look(const QTextCharFormat &f) {
    QJsonObject o;
    const QStringList fam = f.fontFamilies().toStringList();
    if (f.hasProperty(QTextFormat::FontFamilies) && !fam.isEmpty()) o[QStringLiteral("font")] = fam.first();
    if (f.hasProperty(QTextFormat::FontPointSize) && f.fontPointSize() > 0) o[QStringLiteral("size")] = f.fontPointSize();
    else if (f.hasProperty(QTextFormat::FontPixelSize) && f.intProperty(QTextFormat::FontPixelSize) > 0) o[QStringLiteral("size")] = f.intProperty(QTextFormat::FontPixelSize) * 0.75;
    else if (f.hasProperty(QTextFormat::FontSizeAdjustment)) {
        const int n = f.intProperty(QTextFormat::FontSizeAdjustment);
        if (n != 0) o[QStringLiteral("size")] = n >= 3 ? 24 : n == 2 ? 18 : n == 1 ? 14 : 10;
    }
    if (f.hasProperty(QTextFormat::FontWeight) && f.fontWeight() >= QFont::DemiBold) o[QStringLiteral("bold")] = true;
    if (f.fontItalic()) o[QStringLiteral("italic")] = true;
    if (f.fontUnderline()) o[QStringLiteral("underline")] = true;
    if (f.fontStrikeOut()) o[QStringLiteral("strike")] = true;
    if (f.isAnchor() && !f.anchorHref().isEmpty()) o[QStringLiteral("link")] = f.anchorHref();
    else if (f.hasProperty(QTextFormat::ForegroundBrush)) o[QStringLiteral("color")] = int(f.foreground().color().rgb() & 0xFFFFFF);
    if (f.hasProperty(QTextFormat::BackgroundBrush) && f.background().color().alpha() > 0) o[QStringLiteral("highlight")] = int(f.background().color().rgb() & 0xFFFFFF);
    return o;
}

}  // namespace

rust::Vec<rust::String> font_families() {
    rust::Vec<rust::String> out;
    for (const QString &f : QFontDatabase::families()) {
        const QByteArray u = f.toUtf8();
        out.push_back(rust::String(u.constData(), static_cast<std::size_t>(u.size())));
    }
    return out;
}

rust::String html_runs(rust::Str html) {
    Page doc;
    doc.setUndoRedoEnabled(false);
    doc.setHtml(qs(html));
    QJsonArray paragraphs;
    for (QTextBlock b = doc.begin(); b.isValid(); b = b.next()) {
        const QTextBlockFormat bf = b.blockFormat();
        QJsonObject p;
        const Qt::Alignment a = bf.alignment() & Qt::AlignHorizontal_Mask;
        if (a & Qt::AlignHCenter) p[QStringLiteral("align")] = QStringLiteral("center");
        else if (a & Qt::AlignRight) p[QStringLiteral("align")] = QStringLiteral("right");
        else if (a & Qt::AlignJustify) p[QStringLiteral("align")] = QStringLiteral("justified");
        if (bf.lineHeightType() == QTextBlockFormat::ProportionalHeight && bf.lineHeight() > 0) p[QStringLiteral("spacing")] = bf.lineHeight() / 100.0;
        if (const QTextList *l = b.textList()) {
            const int s = l->format().style();
            p[QStringLiteral("list")] = s <= QTextListFormat::ListDecimal;
        }
        QJsonArray runs;
        for (auto it = b.begin(); !it.atEnd(); ++it) {
            const QTextFragment f = it.fragment();
            if (!f.isValid()) continue;
            const QTextCharFormat cf = f.charFormat();
            QJsonObject o = look(cf);
            if (cf.isImageFormat()) {
                const QTextImageFormat im = cf.toImageFormat();
                o[QStringLiteral("picture")] = im.name();
                o[QStringLiteral("width")] = im.width();
                o[QStringLiteral("height")] = im.height();
            }
            o[QStringLiteral("text")] = f.text();
            runs.append(o);
        }
        p[QStringLiteral("runs")] = runs;
        paragraphs.append(p);
    }
    const QByteArray u = QJsonDocument(paragraphs).toJson(QJsonDocument::Compact);
    return rust::String(u.constData(), static_cast<std::size_t>(u.size()));
}

ImageSize picture_png(rust::Slice<const std::uint8_t> data, std::uint32_t max_pixels, bool flat, ReadBuf &out) {
    QImage img;
    if (data.empty() || !img.loadFromData(data.data(), static_cast<int>(data.size()))) return ImageSize{false, 0, 0};
    const int max = static_cast<int>(max_pixels);
    if (img.width() > max || img.height() > max) img = img.scaled(max, max, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (flat) {
        QImage white(img.size(), QImage::Format_RGB32);
        white.fill(Qt::white);
        img.setDevicePixelRatio(1);
        QPainter p(&white);
        p.drawImage(0, 0, img);
        p.end();
        img = white;
    }
    const ImageSize s{true, static_cast<std::uint32_t>(img.width()), static_cast<std::uint32_t>(img.height())};
    return add_png(img, out) ? s : ImageSize{false, 0, 0};
}

bool draw_svg(rust::Str svg, std::uint32_t side, ReadBuf &out) {
    // Qt's SVG picture plugin (qt6-svg-plugins, part of every KDE desktop) draws it.
    QByteArray d(svg.data(), static_cast<qsizetype>(svg.size()));
    QBuffer b(&d);
    b.open(QIODevice::ReadOnly);
    QImageReader r(&b, "svg");
    const QSize natural = r.size();
    if (!natural.isValid() || natural.isEmpty()) return false;
    const int px = static_cast<int>(side);
    r.setScaledSize(natural.scaled(px, px, Qt::KeepAspectRatio).expandedTo(QSize(1, 1)));
    const QImage drawn = r.read();
    if (drawn.isNull()) return false;
    QImage page(px, px, QImage::Format_RGB32);
    page.fill(Qt::white);
    {
        QPainter p(&page);
        p.drawImage((px - drawn.width()) / 2, (px - drawn.height()) / 2, drawn);
    }
    // An empty page isn't a drawing.
    bool ink = false;
    for (int y = 0; y < px && !ink; ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(page.constScanLine(y));
        for (int x = 0; x < px; ++x)
            if (qRed(line[x]) < 200 || qGreen(line[x]) < 200 || qBlue(line[x]) < 200) { ink = true; break; }
    }
    return ink && add_png(page, out);
}

}  // namespace snipboard
