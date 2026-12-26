from std.ffi import OwnedDLHandle
from ..system.openssl import OpenSSL, DigestNames, clear_errors, take_error
from ..system.errors import terminated
from ..text.cstring import copied
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle


struct _API(Movable):
    var EVP_MD_fetch: Function[Int]
    var EVP_CIPHER_fetch: Function[Int]
    var EVP_MD_free: Function[NoneType]
    var EVP_CIPHER_free: Function[NoneType]
    var OPENSSL_init_crypto: Function[Int32]
    var OBJ_NAME_do_all_sorted: Function[NoneType]

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        self.EVP_MD_fetch = crypto.get_function[Int]("EVP_MD_fetch")
        self.EVP_CIPHER_fetch = crypto.get_function[Int]("EVP_CIPHER_fetch")
        self.EVP_MD_free = crypto.get_function[NoneType]("EVP_MD_free")
        self.EVP_CIPHER_free = crypto.get_function[NoneType]("EVP_CIPHER_free")
        self.OPENSSL_init_crypto = crypto.get_function[Int32]("OPENSSL_init_crypto")
        self.OBJ_NAME_do_all_sorted = crypto.get_function[NoneType]("OBJ_NAME_do_all_sorted")


def _load_api() raises -> _API:
    return _API()


def digest_type(lib: OwnedDLHandle, names: DigestNames, name: String) raises -> Int:
    var label = terminated(name)
    names.clear()
    var md = names.find(Span(label))
    if not md:
        _ = take_error(lib)
        raise Error("ERR_CRYPTO_INVALID_DIGEST: " + name)
    return md


comptime Raw = Pointer[NoneType, MutUnsafeUntrackedOrigin]


struct _Name(TrivialRegisterPassable):
    var kind: Int32
    var alias_name: Int32
    var name: Int
    var data: Int


def _collect(item: Raw, state: Raw) abi(.c):
    # The OpenSSL enumeration callback receives the caller's names list.
    var names = state.unsafe_bitcast[List[String]]()
    names[].append(copied(item.unsafe_bitcast[_Name]()[].name))


def names(hashes: Bool) raises -> List[String]:
    ref api = once["crypto_algorithms"](_load_api)[]
    var owner = OpenSSL()
    ref lib = owner.crypto()
    var initialize = api.OPENSSL_init_crypto
    var visit = api.OBJ_NAME_do_all_sorted
    if initialize(UInt64(0x0C), Int(0)) != 1:
        raise Error("ERR_CRYPTO_OPERATION_FAILED: Algorithm registration failed")
    var labels = List[String]()
    visit(Int32(1 if hashes else 2), _collect, Pointer(to=labels))
    var fetch = api.EVP_MD_fetch if hashes else api.EVP_CIPHER_fetch
    var free = api.EVP_MD_free if hashes else api.EVP_CIPHER_free
    var result = List[String]()
    for label in labels:
        var text = label + "\0"
        # OpenSSL needs the address of text for the call.
        var kind = fetch(Int(0), text.as_bytes().unsafe_ptr(), Int(0))
        if kind:
            free(kind)
            result.append(label.copy())
        else:
            clear_errors(lib)
    return result^
