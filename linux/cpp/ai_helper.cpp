// SnipBoard: streaming HTTP for the AI feature, and API keys in KDE Wallet.
#include "snipboard/cpp/ai_helper.h"
#include "snipboard/src/qt_clipboard.cxx.h"

#include <QByteArray>
#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusMessage>
#include <QDBusReply>
#include <QHash>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPointer>
#include <QTimer>
#include <QUrl>

namespace snipboard {

namespace {

struct Request {
    QPointer<QNetworkReply> reply;
    QTimer *timer = nullptr;
    std::uint32_t silence_ms = 0;
    bool done = false;   // finished, timed out or cancelled: nothing more goes to Rust
};

QHash<std::uint32_t, Request *> &requests() {
    static QHash<std::uint32_t, Request *> r;
    return r;
}

void drop_request(std::uint32_t id) {
    Request *r = requests().take(id);
    if (!r) return;
    if (r->timer) {
        r->timer->stop();
        r->timer->deleteLater();
    }
    if (r->reply) r->reply->deleteLater();
    delete r;
}

QNetworkAccessManager *manager() {
    static QNetworkAccessManager *m = nullptr;
    if (m) return m;
    m = new QNetworkAccessManager();
    // Its thread has to end before the program does: otherwise that thread can crash while Qt is being taken down.
    QObject::connect(qApp, &QCoreApplication::aboutToQuit, m, [] {
        for (Request *r : std::as_const(requests())) r->done = true;
        delete m;
        m = nullptr;
    });
    return m;
}

int http_status(QNetworkReply *reply) {
    return reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
}

void send_data(std::uint32_t id, QNetworkReply *reply) {
    const QByteArray d = reply->readAll();
    if (d.isEmpty()) return;
    ai_http_event(id, 0, 0, http_status(reply),
                  rust::Slice<const std::uint8_t>(reinterpret_cast<const std::uint8_t *>(d.constData()), d.size()));
}

}  // namespace

void ai_http_start(std::uint32_t id, rust::Str method, rust::Str url, rust::Slice<const rust::String> headers,
                   rust::Slice<const std::uint8_t> body, std::uint32_t first_ms, std::uint32_t silence_ms) {
    QNetworkRequest req(QUrl(QString::fromUtf8(url.data(), url.size())));
    req.setAttribute(QNetworkRequest::CacheLoadControlAttribute, QNetworkRequest::AlwaysNetwork);
    req.setTransferTimeout(0);
    for (const rust::String &h : headers) {
        const QByteArray line = QByteArray(h.data(), h.size());
        const int colon = line.indexOf(':');
        if (colon > 0) req.setRawHeader(line.left(colon).trimmed(), line.mid(colon + 1).trimmed());
    }
    const QByteArray payload(reinterpret_cast<const char *>(body.data()), body.size());
    const QString m = QString::fromUtf8(method.data(), method.size());
    // A reply that sends us to another computer isn't followed when there's text or an API key to send along.
    const bool secret = m == QLatin1String("POST") || req.hasRawHeader("Authorization");
    req.setAttribute(QNetworkRequest::RedirectPolicyAttribute,
                     secret ? QNetworkRequest::UserVerifiedRedirectPolicy : QNetworkRequest::NoLessSafeRedirectPolicy);
    QNetworkReply *reply = m == QLatin1String("POST") ? manager()->post(req, payload) : manager()->get(req);

    if (secret) {
        QObject::connect(reply, &QNetworkReply::redirected, reply, [reply](const QUrl &to) {
            const QUrl from = reply->url();
            const bool same = to.host() == from.host() && (to.scheme() == from.scheme() || to.scheme() == QLatin1String("https"));
            if (same) emit reply->redirectAllowed();
            else reply->abort();
        });
    }

    auto *r = new Request;
    r->reply = reply;
    r->silence_ms = silence_ms;
    requests().insert(id, r);

    r->timer = new QTimer();
    r->timer->setSingleShot(true);
    QObject::connect(r->timer, &QTimer::timeout, [id] {
        Request *q = requests().value(id);
        if (!q || q->done) return;
        q->done = true;
        const bool started = q->timer->property("started").toBool();
        if (q->reply) q->reply->abort();
        ai_http_event(id, started ? 3 : 2, 0, 0, rust::Slice<const std::uint8_t>());
        drop_request(id);
    });
    if (first_ms > 0) r->timer->start(static_cast<int>(first_ms));

    QObject::connect(reply, &QNetworkReply::readyRead, [id, reply] {
        Request *q = requests().value(id);
        if (!q || q->done) return;
        send_data(id, reply);
    });
    QObject::connect(reply, &QNetworkReply::finished, [id, reply] {
        Request *q = requests().value(id);
        if (!q || q->done) return;
        send_data(id, reply);
        q = requests().value(id);   // Rust may have cancelled it while handling the data
        if (!q || q->done) return;
        q->done = true;
        const int code = static_cast<int>(reply->error());
        const int status = http_status(reply);
        drop_request(id);
        ai_http_event(id, 1, code, status, rust::Slice<const std::uint8_t>());
    });
}

void ai_http_activity(std::uint32_t id) {
    Request *r = requests().value(id);
    if (!r || r->done || !r->timer) return;
    r->timer->setProperty("started", true);
    if (r->silence_ms > 0) r->timer->start(static_cast<int>(r->silence_ms));
    else r->timer->stop();
}

void ai_http_cancel(std::uint32_t id) {
    Request *r = requests().value(id);
    if (!r) return;
    r->done = true;
    if (r->reply) r->reply->abort();
    drop_request(id);
}

void ai_timer(std::uint32_t id, std::uint32_t ms) {
    QTimer::singleShot(static_cast<int>(ms), [id] { ai_http_event(id, 1, -100, 0, rust::Slice<const std::uint8_t>()); });
}

// ---- KDE Wallet (org.kde.KWallet over D-Bus) ----

namespace {

const QString kAppId = QStringLiteral("SnipBoard");
const QString kFolder = QStringLiteral("SnipBoard");

struct Wallet {
    QString service, path;
};

bool wallet_service(Wallet &w) {
    QDBusConnectionInterface *bus = QDBusConnection::sessionBus().interface();
    if (!bus) return false;
    for (const char *v : {"6", "5"}) {
        const QString service = QStringLiteral("org.kde.kwalletd") + QLatin1String(v);
        if (bus->isServiceRegistered(service)) {
            w.service = service;
            w.path = QStringLiteral("/modules/kwalletd") + QLatin1String(v);
            return true;
        }
    }
    // Not running yet: D-Bus can start it.
    const QStringList activatable = QDBusReply<QStringList>(bus->call(QStringLiteral("ListActivatableNames"))).value();
    if (activatable.contains(QStringLiteral("org.kde.kwalletd6"))) {
        w.service = QStringLiteral("org.kde.kwalletd6");
        w.path = QStringLiteral("/modules/kwalletd6");
        return true;
    }
    return false;
}

QVariant wallet_method(const Wallet &w, const QString &name, const QList<QVariant> &args, int timeout_ms, QString *error) {
    QDBusMessage msg = QDBusMessage::createMethodCall(w.service, w.path, QStringLiteral("org.kde.KWallet"), name);
    msg.setArguments(args);
    const QDBusMessage reply = QDBusConnection::sessionBus().call(msg, QDBus::Block, timeout_ms);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty()) {
        if (error) *error = reply.errorMessage().isEmpty() ? QStringLiteral("no reply") : reply.errorMessage();
        return QVariant();
    }
    return reply.arguments().first();
}

WalletResult result(bool ok, const QString &value, const QString &error) {
    return WalletResult{ok, rust::String(value.toStdString()), rust::String(error.toStdString())};
}

}  // namespace

WalletResult wallet_call(rust::Str op_in, rust::Str key_in, rust::Str value_in) {
    const QString op = QString::fromUtf8(op_in.data(), op_in.size());
    const QString key = QString::fromUtf8(key_in.data(), key_in.size());
    const QString value = QString::fromUtf8(value_in.data(), value_in.size());
    Wallet w;
    if (!wallet_service(w)) return result(false, {}, QStringLiteral("KDE Wallet isn't installed or isn't running."));
    QString err;
    const QVariant enabled = wallet_method(w, QStringLiteral("isEnabled"), {}, 5000, &err);
    if (!enabled.isValid()) return result(false, {}, QStringLiteral("KDE Wallet didn't answer (%1).").arg(err));
    if (!enabled.toBool())
        return result(false, {}, QStringLiteral("KDE Wallet is turned off. Turn it on in System Settings > KDE Wallet."));
    if (op == QLatin1String("available")) return result(true, {}, {});

    const QString wallet = wallet_method(w, QStringLiteral("networkWallet"), {}, 5000, &err).toString();
    if (wallet.isEmpty()) return result(false, {}, QStringLiteral("KDE Wallet has no wallet to use."));
    // Opening may ask for the wallet's password, so it gets two minutes.
    const QVariant handleV = wallet_method(w, QStringLiteral("open"), {wallet, QVariant::fromValue(qlonglong(0)), kAppId}, 120000, &err);
    const int handle = handleV.isValid() ? handleV.toInt() : -1;
    if (handle < 0) return result(false, {}, QStringLiteral("KDE Wallet stayed locked, so the key couldn't be reached."));

    if (op == QLatin1String("read")) {
        const bool has = wallet_method(w, QStringLiteral("hasEntry"), {handle, kFolder, key, kAppId}, 10000, &err).toBool();
        if (!has) return result(true, {}, {});
        const QVariant v = wallet_method(w, QStringLiteral("readPassword"), {handle, kFolder, key, kAppId}, 10000, &err);
        if (!v.isValid()) return result(false, {}, QStringLiteral("KDE Wallet couldn't read the key (%1).").arg(err));
        return result(true, v.toString(), {});
    }
    if (op == QLatin1String("write")) {
        if (!wallet_method(w, QStringLiteral("hasFolder"), {handle, kFolder, kAppId}, 10000, &err).toBool())
            wallet_method(w, QStringLiteral("createFolder"), {handle, kFolder, kAppId}, 10000, &err);
        const QVariant v = wallet_method(w, QStringLiteral("writePassword"), {handle, kFolder, key, value, kAppId}, 10000, &err);
        if (!v.isValid() || v.toInt() != 0) return result(false, {}, QStringLiteral("KDE Wallet couldn't save the key."));
        return result(true, {}, {});
    }
    if (op == QLatin1String("remove")) {
        wallet_method(w, QStringLiteral("removeEntry"), {handle, kFolder, key, kAppId}, 10000, &err);
        return result(true, {}, {});
    }
    return result(false, {}, QStringLiteral("unknown wallet operation"));
}

}  // namespace snipboard
