// SnipBoard: KDE's global shortcuts over D-Bus (org.kde.kglobalaccel).
#include "snipboard/cpp/kde_shortcuts.h"
#include "snipboard/src/qt_clipboard.cxx.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusMetaType>
#include <QStringList>

namespace snipboard {

namespace {

constexpr int kTimeoutMs = 2000;

QString qs(const rust::String &s) { return QString::fromUtf8(s.data(), static_cast<qsizetype>(s.size())); }
rust::String rs(const QString &s) { return rust::String(s.toStdString()); }

// Only if the service is running: asking must not start it on another desktop.
QDBusMessage call(const QString &method, const QList<QVariant> &args) {
    const QString service = QStringLiteral("org.kde.kglobalaccel");
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected() || !bus.interface()->isServiceRegistered(service)) return QDBusMessage();
    QDBusMessage m = QDBusMessage::createMethodCall(service, QStringLiteral("/kglobalaccel"), QStringLiteral("org.kde.KGlobalAccel"), method);
    m.setArguments(args);
    return bus.call(m, QDBus::Block, kTimeoutMs);
}

QStringList action_id(const KdeShortcut &a) { return {qs(a.component), qs(a.action), qs(a.component_name), qs(a.action_name)}; }

}  // namespace

KdeShortcut kde_shortcut_holder(std::int32_t key) {
    KdeShortcut out{};
    const QDBusMessage r = call(QStringLiteral("getGlobalShortcutsByKey"), {static_cast<int>(key)});
    if (r.type() != QDBusMessage::ReplyMessage || r.signature() != QStringLiteral("a(ssssssaiai)")) return out;
    const QDBusArgument arg = r.arguments().constFirst().value<QDBusArgument>();
    arg.beginArray();
    if (!arg.atEnd()) {
        QString action, action_name, component, component_name, context, context_name;
        QList<int> keys, defaults;
        arg.beginStructure();
        arg >> action >> action_name >> component >> component_name >> context >> context_name >> keys >> defaults;
        arg.endStructure();
        out.found = !component.isEmpty() && !action.isEmpty();
        out.component = rs(component);
        out.action = rs(action);
        out.component_name = rs(component_name);
        out.action_name = rs(action_name);
    }
    return out;
}

rust::Vec<std::int32_t> kde_action_keys(const KdeShortcut &action) {
    rust::Vec<std::int32_t> out;
    const QDBusMessage r = call(QStringLiteral("shortcut"), {action_id(action)});
    if (r.type() != QDBusMessage::ReplyMessage || r.arguments().isEmpty()) return out;
    for (int k : qdbus_cast<QList<int>>(r.arguments().constFirst())) {
        if (k != 0) out.push_back(k);
    }
    return out;
}

bool kde_set_keys(const KdeShortcut &action, rust::Slice<const std::int32_t> keys) {
    qDBusRegisterMetaType<QList<int>>();
    QList<int> list(keys.begin(), keys.end());
    return call(QStringLiteral("setForeignShortcut"), {action_id(action), QVariant::fromValue(list)}).type() == QDBusMessage::ReplyMessage;
}

}  // namespace snipboard
