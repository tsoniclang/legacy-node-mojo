from std.ffi import OwnedDLHandle
from ..system.openssl import OpenSSL, clear_errors
from ..system.errors import terminated
from .functions import control, update, finish, IV_LENGTH, GET_TAG, SET_TAG
from .material import require_success
from .pkey import require_pointer
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle


struct _API(Movable):
    var EVP_CIPHER_CTX_new: Function[Int]
    var EVP_CIPHER_CTX_free: Function[NoneType]
    var EVP_CIPHER_fetch: Function[Int]
    var EVP_CIPHER_free: Function[NoneType]
    var EVP_CIPHER_CTX_set_padding: Function[Int32]
    var EVP_CipherInit_ex: Function[Int32]
    var EVP_CIPHER_get_flags: Function[UInt64]
    var EVP_CIPHER_get_key_length: Function[Int32]
    var EVP_CIPHER_get_iv_length: Function[Int32]

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        self.EVP_CIPHER_CTX_new = crypto.get_function[Int]("EVP_CIPHER_CTX_new")
        self.EVP_CIPHER_CTX_free = crypto.get_function[NoneType]("EVP_CIPHER_CTX_free")
        self.EVP_CIPHER_fetch = crypto.get_function[Int]("EVP_CIPHER_fetch")
        self.EVP_CIPHER_free = crypto.get_function[NoneType]("EVP_CIPHER_free")
        self.EVP_CIPHER_CTX_set_padding = crypto.get_function[Int32]("EVP_CIPHER_CTX_set_padding")
        self.EVP_CipherInit_ex = crypto.get_function[Int32]("EVP_CipherInit_ex")
        self.EVP_CIPHER_get_flags = crypto.get_function[UInt64]("EVP_CIPHER_get_flags")
        self.EVP_CIPHER_get_key_length = crypto.get_function[Int32]("EVP_CIPHER_get_key_length")
        self.EVP_CIPHER_get_iv_length = crypto.get_function[Int32]("EVP_CIPHER_get_iv_length")


def _load_api() raises -> _API:
    return _API()


def invalid_state() -> Error:
    return Error("ERR_CRYPTO_INVALID_STATE: Invalid state for this operation")


struct Transform(Movable):
    var owner: OpenSSL
    var ctx: Int
    var release: Function[NoneType]
    var encrypt: Bool
    var authenticated: Bool
    var tagged: Bool
    var saved: List[UInt8]

    def __init__(out self, name: String, key: Span[UInt8, _], iv: Span[UInt8, _], encrypt: Bool) raises:
        ref api = once["crypto_transform"](_load_api)[]
        var library = OpenSSL()
        ref lib = library.crypto()
        var allocate = api.EVP_CIPHER_CTX_new
        var drop = api.EVP_CIPHER_CTX_free
        var fetch = api.EVP_CIPHER_fetch
        var release = api.EVP_CIPHER_free
        var label = terminated(name)
        clear_errors(lib)
        # OpenSSL needs the address of label for the call.
        var kind = fetch(Int(0), label.unsafe_ptr(), Int(0))
        if not kind:
            clear_errors(lib)
            raise Error("ERR_CRYPTO_UNKNOWN_CIPHER: " + name)
        var ctx = 0
        var authenticated: Bool
        try:
            ctx = require_pointer(lib, allocate(), "Cipher initialization")
            authenticated = _Setup(kind, encrypt).start(lib, ctx, key, iv)
        except problem:
            if ctx:
                drop(ctx)
            raise problem^
        finally:
            release(kind)
        self.owner = library^
        self.ctx = ctx
        self.release = drop
        self.encrypt = encrypt
        self.authenticated = authenticated
        self.tagged = False
        self.saved = []

    def __deinit__(deinit self):
        self._close()

    def _close(mut self):
        if self.ctx:
            self.release(self.ctx)
            self.ctx = 0

    def update(mut self, data: Span[UInt8, _]) raises -> List[UInt8]:
        if not self.ctx:
            raise Error("Trying to add data in unsupported state")
        # The extra block covers the cipher's maximum pending output.
        var result = List[UInt8](unsafe_uninit_length=len(data) + 32)
        var size = update(self.owner.crypto(), self.ctx, Int(result.unsafe_ptr()), data)
        result.shrink(size)
        return result^

    def aad(mut self, data: Span[UInt8, _]) raises:
        if not self.ctx or not self.authenticated:
            raise invalid_state()
        _ = update(self.owner.crypto(), self.ctx, 0, data)

    def authenticate(mut self, data: Span[UInt8, _]) raises:
        if not self.ctx or self.encrypt or not self.authenticated or self.tagged:
            raise invalid_state()
        if len(data) != 16:
            raise Error("ERR_CRYPTO_INVALID_AUTH_TAG: Expected a 16 byte tag")
        # OpenSSL needs the address of data for the call.
        control(self.owner.crypto(), self.ctx, SET_TAG, len(data), Int(data.unsafe_ptr()))
        self.tagged = True

    def tag(self) raises -> List[UInt8]:
        if not self.saved:
            raise invalid_state()
        return self.saved.copy()

    def padding(mut self, enabled: Bool) raises:
        ref api = once["crypto_transform"](_load_api)[]
        if not self.ctx:
            raise invalid_state()
        ref lib = self.owner.crypto()
        var pad = api.EVP_CIPHER_CTX_set_padding
        require_success(lib, pad(self.ctx, Int32(enabled)), "Padding")

    def finish(mut self) raises -> List[UInt8]:
        if not self.ctx:
            raise invalid_state()
        var verify = self.authenticated and not self.encrypt
        try:
            if verify and not self.tagged:
                raise invalid_state()
            ref lib = self.owner.crypto()
            # The final block bounds the remaining cipher output.
            var result = List[UInt8](unsafe_uninit_length=32)
            var size = finish(lib, self.ctx, Int(result.unsafe_ptr()))
            result.shrink(size)
            if self.authenticated and self.encrypt:
                var tag = List[UInt8](length=16, fill=0)
                control(lib, self.ctx, GET_TAG, len(tag), Int(tag.unsafe_ptr()))
                self.saved = tag^
            return result^
        except problem:
            if verify:
                raise Error("Unsupported state or unable to authenticate data")
            raise problem^
        finally:
            self._close()


@fieldwise_init
struct _Setup(TrivialRegisterPassable):
    var kind: Int
    var encrypt: Bool

    def start(self, lib: OwnedDLHandle, ctx: Int, key: Span[UInt8, _], iv: Span[UInt8, _]) raises -> Bool:
        ref api = once["crypto_transform"](_load_api)[]
        var size = len(iv)
        var begin = api.EVP_CipherInit_ex
        var flags = api.EVP_CIPHER_get_flags
        var key_length = api.EVP_CIPHER_get_key_length
        var iv_length = api.EVP_CIPHER_get_iv_length
        if len(key) != Int(key_length(self.kind)):
            raise Error("ERR_CRYPTO_INVALID_KEYLEN: Invalid key length")
        var direction = Int32(self.encrypt)
        require_success(lib, begin(ctx, self.kind, Int(0), Int(0), Int(0), direction), "Cipher")
        var aead = flags(self.kind) & UInt64(0x200000) != 0
        if aead:
            control(lib, ctx, IV_LENGTH, size, 0)
        elif size != Int(iv_length(self.kind)):
            raise Error("ERR_CRYPTO_INVALID_IV: Invalid initialization vector")
        # The native calls borrow addresses from live storage (iv, key).
        var address = Int(iv.unsafe_ptr()) if size else 0
        var status = begin(ctx, Int(0), Int(0), key.unsafe_ptr(), address, direction)
        require_success(lib, status, "Cipher key and IV")
        return aead
