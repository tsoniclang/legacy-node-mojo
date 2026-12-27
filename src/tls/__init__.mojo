from ..network.context import NativeContext, tlsContext, Get, configure_suites
from ..system.openssl import symbol
from ..network.tls import NativeSession
from ..text.cstring import copied
from .peer import certificate
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle, ssl_handle


struct _API(Movable):
    var SSL_get_version: Function[Int]
    var SSL_get_servername: Function[Int]
    var SSL_get_current_cipher: Function[Int]
    var SSL_CIPHER_get_name: Get
    var OPENSSL_sk_num: def(Int) thin abi(.c) -> Int32
    var OPENSSL_sk_value: def(Int, Int32) thin abi(.c) -> Int
    var SSL_CTX_get_ciphers: Get

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        ref ssl = ssl_handle()[]
        self.SSL_get_version = ssl.get_function[Int]("SSL_get_version")
        self.SSL_get_servername = ssl.get_function[Int]("SSL_get_servername")
        self.SSL_get_current_cipher = ssl.get_function[Int]("SSL_get_current_cipher")
        self.SSL_CIPHER_get_name = symbol[Get](ssl, "SSL_CIPHER_get_name")
        self.OPENSSL_sk_num = symbol[def(Int) thin abi(.c) -> Int32](crypto, "OPENSSL_sk_num")
        self.OPENSSL_sk_value = symbol[def(Int, Int32) thin abi(.c) -> Int](crypto, "OPENSSL_sk_value")
        self.SSL_CTX_get_ciphers = symbol[Get](ssl, "SSL_CTX_get_ciphers")


def _load_api() raises -> _API:
    return _API()


def peerCertificate(session: NativeSession) raises -> Optional[List[String]]:
    ref state = session.state[]
    var cert = state.api[].SSL_get0_peer_certificate(state.ssl)
    if not cert:
        return None
    return certificate(state.active.state[].library.crypto(), cert)


def protocol(session: NativeSession) raises -> Optional[String]:
    ref api = once["tls_init"](_load_api)[]
    ref state = session.state[]
    var version = api.SSL_get_version
    var address = version(state.ssl)
    if not address:
        return None
    return copied(address)


def servername(session: NativeSession) raises -> Optional[String]:
    ref api = once["tls_init"](_load_api)[]
    ref state = session.state[]
    var name = api.SSL_get_servername
    var address = name(state.ssl, Int32(0))
    if not address:
        return None
    return copied(address)


def cipherName(session: NativeSession) raises -> Optional[String]:
    ref api = once["tls_init"](_load_api)[]
    ref state = session.state[]
    var current = api.SSL_get_current_cipher
    var name = api.SSL_CIPHER_get_name
    var cipher = current(state.ssl)
    if not cipher:
        return None
    return copied(name(cipher))


def nativeCiphers() raises -> List[String]:
    var context = tlsContext(False, False, True, 0x303, 0x304)
    _include_ccm(context)
    return _ciphers(context)


def _include_ccm(context: NativeContext) raises:
    ref state = context.state[]
    var suites = String(
        "TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256:",
        "TLS_AES_128_CCM_SHA256:TLS_AES_128_CCM_8_SHA256",
    )
    configure_suites(state, suites)


def _ciphers(context: NativeContext) raises -> List[String]:
    ref api = once["tls_init"](_load_api)[]
    ref state = context.state[]
    var size = api.OPENSSL_sk_num
    var entry = api.OPENSSL_sk_value
    var names = api.SSL_CIPHER_get_name
    var ciphers = api.SSL_CTX_get_ciphers
    var stack = ciphers(state.pointer)
    var result = List[String]()
    for i in range(Int(size(stack))):
        var name = copied(names(entry(stack, Int32(i)))).lower()
        var position = 0
        while position < len(result) and result[position] < name:
            position += 1
        if position == len(result) or result[position] != name:
            result.insert(position, name^)
    return result^
