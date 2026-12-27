from tsonic_native.node_mojo.fs import readText
from tsonic_native.node_mojo.network.context import tlsContext, contextCertificates, contextKey
from tsonic_native.node_mojo.network.tls import tlsSession, tlsHandshake, tlsTake, tlsFeed
from tsonic_native.node_mojo.tls import peerCertificate
from check import check, section
from tsonic_native.node_mojo.crypto.keys import Generation, load_key
from tsonic_native.node_mojo.crypto.signing import sign, verify
from tsonic_native.node_mojo.crypto.transform import Transform
from tsonic_native.node_mojo.crypto.derivation import agreement
from tsonic_native.node_mojo.system.openssl import digests, crypto_handle


def exercise(options: Generation, algorithm: Optional[String]) raises:
    var pair = options.generate()
    check("public", pair[0].startswith("-----BEGIN PUBLIC KEY-----"))
    check("private", pair[1].startswith("-----BEGIN PRIVATE KEY-----"))
    var public = load_key(pair[0].as_bytes(), False)
    var private = load_key(pair[1].as_bytes(), True)
    var data: List[UInt8] = [1, 2, 3]
    var signature = sign(digests(), algorithm, Span(data), private)
    check("signature", verify(digests(), algorithm, Span(data), public, Span(signature)))
    if options.kind == "ec":
        var other = options.generate()
        var peer = load_key(other[0].as_bytes(), False)
        var secret = agreement(crypto_handle()[], private, peer)
        var second = load_key(other[1].as_bytes(), True)
        var reverse = agreement(crypto_handle()[], second, public)
        check("agreement", len(secret.data) == 32 and secret.data == reverse.data)


def transform() raises:
    var key = List[UInt8](length=16, fill=0)
    var iv = List[UInt8](length=16, fill=1)
    var data: List[UInt8] = [1, 2, 3]
    var enc = Transform("aes-128-cbc", Span(key), Span(iv), True)
    var cipher = enc.update(Span(data))
    cipher.extend(enc.finish())
    var dec = Transform("aes-128-cbc", Span(key), Span(iv), False)
    var plain = dec.update(Span(cipher))
    plain.extend(dec.finish())
    check("transform", plain == data)


def peer() raises:
    var context = tlsContext(True, False, False, 0x303, 0x304)
    contextCertificates(context, readText("peer.crt", "utf8"), False)
    contextKey(context, readText("peer.key", "utf8"), "")
    var server = tlsSession(context, False)
    var client = tlsSession(tlsContext(False, False, False, 0x303, 0x304), False)
    for _ in range(8):
        if tlsHandshake(client):
            var info = peerCertificate(client)
            check("peer", info and len(info.value()) == 6 and "localhost" in info.value()[0])
            return
        var request = tlsTake(client)
        if request:
            tlsFeed(server, Span(request))
        _ = tlsHandshake(server)
        var response = tlsTake(server)
        if response:
            tlsFeed(client, Span(response))
    raise Error("TLS handshake did not finish")


def main() raises:
    section("own")
    exercise(Generation("ec", None, String("prime256v1")), String("sha256"))
    exercise(Generation("rsa", UInt32(2048), None), String("sha256"))
    exercise(Generation("ed25519", None, None), None)
    transform()
    peer()
