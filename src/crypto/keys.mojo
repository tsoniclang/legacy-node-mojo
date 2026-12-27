from std.ffi import OwnedDLHandle
from std.memory import ArcPointer
from ..system.openssl import clear_errors, take_error
from ..system.errors import terminated
from ..text.cstring import copied
from .handles import NativeCryptoKey
from .material import Details, Key, PKey, Secret, require_success
from .pkey import generate_key, require_pointer, to_spki, from_der
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle


struct _API(Movable):
    var PEM_read_bio_PrivateKey: Function[Int]
    var PEM_read_bio_PUBKEY: Function[Int]
    var EVP_PKEY_get0_type_name: Function[Int]
    var BIO_new_mem_buf: Function[Int]
    var BIO_free: Function[Int32]
    var BIO_s_mem: Function[Int]
    var BIO_new: Function[Int]
    var BIO_ctrl_pending: Function[Int]
    var BIO_read_ex: Function[Int32]
    var PEM_write_bio_PKCS8PrivateKey: Function[Int32]
    var PEM_write_bio_PUBKEY: Function[Int32]

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        self.PEM_read_bio_PrivateKey = crypto.get_function[Int]("PEM_read_bio_PrivateKey")
        self.PEM_read_bio_PUBKEY = crypto.get_function[Int]("PEM_read_bio_PUBKEY")
        self.EVP_PKEY_get0_type_name = crypto.get_function[Int]("EVP_PKEY_get0_type_name")
        self.BIO_new_mem_buf = crypto.get_function[Int]("BIO_new_mem_buf")
        self.BIO_free = crypto.get_function[Int32]("BIO_free")
        self.BIO_s_mem = crypto.get_function[Int]("BIO_s_mem")
        self.BIO_new = crypto.get_function[Int]("BIO_new")
        self.BIO_ctrl_pending = crypto.get_function[Int]("BIO_ctrl_pending")
        self.BIO_read_ex = crypto.get_function[Int32]("BIO_read_ex")
        self.PEM_write_bio_PKCS8PrivateKey = crypto.get_function[Int32]("PEM_write_bio_PKCS8PrivateKey")
        self.PEM_write_bio_PUBKEY = crypto.get_function[Int32]("PEM_write_bio_PUBKEY")


def _load_api() raises -> _API:
    return _API()


def wrong_key() -> Error:
    return Error("ERR_CRYPTO_INVALID_KEY_OBJECT_TYPE: Incompatible key")


def _wrap(var material: PKey, private: Bool) raises -> NativeCryptoKey:
    ref api = once["crypto_keys"](_load_api)[]
    ref lib = material.owner.crypto()
    var name = api.EVP_PKEY_get0_type_name
    var label = copied(require_pointer(lib, name(material.address), "Missing key type"))
    var info = Details(label.lower(), None, None, None)
    info.kind = "private" if private else "public"
    return NativeCryptoKey(ArcPointer(Key(info^, material^)))


def secret_key(data: Span[UInt8, _]) raises -> NativeCryptoKey:
    var bytes = List[UInt8]()
    bytes.extend(data)
    var info = Details("", None, None, None)
    info.kind = "secret"
    return NativeCryptoKey(ArcPointer(Key(info^, Secret(bytes^))))


def public_key(key: NativeCryptoKey) raises -> NativeCryptoKey:
    if key.key[].info.kind != "private":
        raise wrong_key()
    var result = PKey()
    ref lib = result.owner.crypto()
    var bytes = to_spki(lib, key.key[].asymmetric.value())
    result.address = from_der(lib, bytes, False)
    return _wrap(result^, False)


def _load(lib: OwnedDLHandle, text: Span[UInt8, _], private: Bool) raises -> Int:
    ref api = once["crypto_keys"](_load_api)[]
    if not len(text) or len(text) > 2147483647:
        return 0
    var memory = api.BIO_new_mem_buf
    var close = api.BIO_free
    var read = api.PEM_read_bio_PrivateKey if private else api.PEM_read_bio_PUBKEY
    # OpenSSL needs the address of text for the call.
    var bio = require_pointer(lib, memory(text.unsafe_ptr(), Int32(len(text))), "PEM input")
    try:
        clear_errors(lib)
        # Explicit empty password prevents an interactive password prompt.
        var empty = UInt8(0)
        var key = read(bio, Int(0), Int(0), Pointer(to=empty))
        if not key:
            _ = take_error(lib)
        return key
    finally:
        _ = close(bio)


def load_key(text: Span[UInt8, _], private: Bool) raises -> NativeCryptoKey:
    var result = PKey()
    ref lib = result.owner.crypto()
    result.address = _load(lib, text, private)
    if result.address:
        return _wrap(result^, private)
    if not private:
        result.address = _load(lib, text, True)
        if result.address:
            var input = _wrap(result^, True)
            return public_key(input)
    raise Error("ERR_OSSL_UNSUPPORTED: Cannot decode PEM key")


def _pem(lib: OwnedDLHandle, key: PKey, private: Bool) raises -> String:
    ref api = once["crypto_keys"](_load_api)[]
    var memory = api.BIO_s_mem
    var create = api.BIO_new
    var close = api.BIO_free
    var pending = api.BIO_ctrl_pending
    var read = api.BIO_read_ex
    var bio = require_pointer(lib, create(memory()), "PEM output")
    try:
        clear_errors(lib)
        if private:
            var write_key = api.PEM_write_bio_PKCS8PrivateKey
            var status = write_key(bio, key.address, Int(0), Int(0), Int32(0), Int(0), Int(0))
            require_success(lib, status, "Private key export")
        else:
            var write_key = api.PEM_write_bio_PUBKEY
            require_success(lib, write_key(bio, key.address), "Public key export")
        var size = pending(bio)
        # The BIO reports the byte count to copy before it is freed.
        var bytes = List[UInt8](unsafe_uninit_length=size)
        var read_count = 0
        require_success(lib, read(bio, bytes.unsafe_ptr(), size, Pointer(to=read_count)), "PEM read")
        if read_count != size:
            raise Error("Incomplete PEM output")
        return String(from_utf8_lossy=bytes)
    finally:
        _ = close(bio)


@fieldwise_init
struct Generation(Movable):
    var kind: String
    var bits: Optional[UInt32]
    var curve: Optional[String]

    def generate(self) raises -> Tuple[String, String]:
        if self.kind == "ec" and not self.curve:
            raise Error("ERR_INVALID_ARG_TYPE: Expected a named curve")
        if self.kind == "rsa" and not self.bits:
            raise Error("ERR_INVALID_ARG_TYPE: Expected a modulus length")
        var name = self.curve.value().copy() if self.curve else String()
        _ = terminated(name)
        var bits = self.bits.value() if self.bits else UInt32(0)
        if bits > 2147483647:
            raise Error("ERR_OUT_OF_RANGE: Invalid modulus length")
        var key = PKey()
        ref lib = key.owner.crypto()
        var kind = self.kind.upper()
        try:
            key.address = generate_key(lib, kind, name, Int32(bits), [1, 0, 1])
        except problem:
            if kind == "RSA" and bits < 512:
                raise Error("ERR_OSSL_KEY_SIZE_TOO_SMALL: Key size too small")
            raise problem^
        return (_pem(lib, key, False), _pem(lib, key, True))
