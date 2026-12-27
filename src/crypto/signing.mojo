from ..system.openssl import DigestCalls
from ..system.openssl import clear_errors
from .algorithms import digest_type
from .functions import sign_value, verify_value
from .handles import NativeCryptoKey
from .hash import DigestState
from .keys import load_key, wrong_key
from .material import require_success
from .pkey import address
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle


struct _API(Movable):
    var EVP_DigestSignInit: Function[Int32]
    var EVP_DigestVerifyInit: Function[Int32]
    var EVP_PKEY_get_size: Function[Int32]
    var EVP_SignFinal: Function[Int32]
    var EVP_VerifyFinal: Function[Int32]

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        self.EVP_DigestSignInit = crypto.get_function[Int32]("EVP_DigestSignInit")
        self.EVP_DigestVerifyInit = crypto.get_function[Int32]("EVP_DigestVerifyInit")
        self.EVP_PKEY_get_size = crypto.get_function[Int32]("EVP_PKEY_get_size")
        self.EVP_SignFinal = crypto.get_function[Int32]("EVP_SignFinal")
        self.EVP_VerifyFinal = crypto.get_function[Int32]("EVP_VerifyFinal")


def _load_api() raises -> _API:
    return _API()


struct Signing(Movable):
    var digest: DigestState

    def __init__(out self, calls: Pointer[DigestCalls, ImmUntrackedOrigin], algorithm: String) raises:
        var state = DigestState(calls)
        state.start(algorithm)
        self.digest = state^

    def update(mut self, data: Span[UInt8, _]) raises:
        if not self.digest.context:
            raise Error("ERR_CRYPTO_INVALID_STATE: No active signature operation")
        self.digest.update(data)

    def sign(mut self, pem: Span[UInt8, _]) raises -> List[UInt8]:
        var key = load_key(pem, True)
        return self._sign(key)

    def _sign(mut self, key: NativeCryptoKey) raises -> List[UInt8]:
        ref api = once["crypto_signing"](_load_api)[]
        var ctx = self.digest.active()
        try:
            ref lib = self.digest.calls[].library[]
            var size = api.EVP_PKEY_get_size
            var write = api.EVP_SignFinal
            var limit = size(address(key))
            if limit <= 0:
                raise wrong_key()
            # OpenSSL writes into reserved storage and only the filled bytes are read.
            var signature = List[UInt8](unsafe_uninit_length=Int(limit))
            var length = UInt32(0)
            clear_errors(lib)
            var status = write(ctx, signature.unsafe_ptr(), Pointer(to=length), address(key))
            require_success(lib, status, "Signing failed")
            signature.shrink(Int(length))
            return signature^
        finally:
            self.digest.close()

    def verify(mut self, pem: Span[UInt8, _], signature: Span[UInt8, _]) raises -> Bool:
        var key = load_key(pem, False)
        return self._verify(key, signature)

    def _verify(mut self, key: NativeCryptoKey, signature: Span[UInt8, _]) raises -> Bool:
        ref api = once["crypto_signing"](_load_api)[]
        var ctx = self.digest.active()
        try:
            ref lib = self.digest.calls[].library[]
            var check = api.EVP_VerifyFinal
            clear_errors(lib)
            # EVP_VerifyFinal needs the address of signature for the call.
            var status = check(ctx, signature.unsafe_ptr(), UInt32(len(signature)), address(key))
            if status != 1:
                clear_errors(lib)
            return status == 1
        finally:
            self.digest.close()


def initialize(mut state: DigestState, algorithm: Optional[String], key: NativeCryptoKey, signing: Bool) raises:
    ref api = once["crypto_signing"](_load_api)[]
    ref kind = key.key[].info.kind
    if kind == "secret" or (signing and kind != "private"):
        raise wrong_key()
    ref lib = state.calls[].library[]
    var md = digest_type(lib, state.calls[].names, algorithm.value()) if algorithm else 0
    var begin = api.EVP_DigestSignInit if signing else api.EVP_DigestVerifyInit
    clear_errors(lib)
    require_success(lib, begin(state.context, Int(0), md, Int(0), address(key)), "Signature setup")


def sign(calls: Pointer[DigestCalls, ImmUntrackedOrigin], algorithm: Optional[String], data: Span[UInt8, _], key: NativeCryptoKey) raises -> List[UInt8]:
    var state = DigestState(calls)
    initialize(state, algorithm, key, True)
    return _sign_value(state, data)


def _sign_value(state: DigestState, data: Span[UInt8, _]) raises -> List[UInt8]:
    return sign_value(state.calls[].library[], state.context, data)


def verify(
    calls: Pointer[DigestCalls, ImmUntrackedOrigin], algorithm: Optional[String], data: Span[UInt8, _], key: NativeCryptoKey, signature: Span[UInt8, _]
) raises -> Bool:
    var state = DigestState(calls)
    initialize(state, algorithm, key, False)
    return _verify_value(state, signature, data)


def _verify_value(state: DigestState, signature: Span[UInt8, _], data: Span[UInt8, _]) raises -> Bool:
    return verify_value(state.calls[].library[], state.context, signature, data)
