from std.ffi import OwnedDLHandle
from ..system.openssl import clear_errors
from ..text.cstring import copied
from ..system.loader import service as once
from ..system.openssl import Function, crypto_handle


struct _API(Movable):
    var ASN1_TIME_print: Function[Int32]
    var GENERAL_NAME_print: Function[Int32]
    var CRYPTO_free: Function[NoneType]
    var X509_NAME_ENTRY_get_data: Function[Int]
    var ASN1_STRING_to_UTF8: Function[Int32]
    var OBJ_obj2nid: Function[Int32]
    var OBJ_nid2sn: Function[Int]
    var OBJ_obj2txt: Function[Int32]
    var X509_NAME_entry_count: Function[Int32]
    var X509_NAME_get_entry: Function[Int]
    var X509_NAME_ENTRY_get_object: Function[Int]
    var BIO_free: Function[Int32]
    var BIO_s_mem: Function[Int]
    var BIO_new: Function[Int]
    var BIO_ctrl: Function[Int]
    var GENERAL_NAME_get0_value: Function[Int]
    var ASN1_STRING_length: Function[Int32]
    var ASN1_STRING_get0_data: Function[Int]
    var GENERAL_NAMES_free: Function[NoneType]
    var X509_get_ext_d2i: Function[Int]
    var OPENSSL_sk_num: Function[Int32]
    var OPENSSL_sk_value: Function[Int]
    var X509_digest: Function[Int32]
    var EVP_sha256: Function[Int]
    var X509_get_subject_name: Function[Int]
    var X509_get_issuer_name: Function[Int]
    var X509_get0_notBefore: Function[Int]
    var X509_get0_notAfter: Function[Int]

    def __init__(out self) raises:
        ref crypto = crypto_handle()[]
        self.ASN1_TIME_print = crypto.get_function[Int32]("ASN1_TIME_print")
        self.GENERAL_NAME_print = crypto.get_function[Int32]("GENERAL_NAME_print")
        self.CRYPTO_free = crypto.get_function[NoneType]("CRYPTO_free")
        self.X509_NAME_ENTRY_get_data = crypto.get_function[Int]("X509_NAME_ENTRY_get_data")
        self.ASN1_STRING_to_UTF8 = crypto.get_function[Int32]("ASN1_STRING_to_UTF8")
        self.OBJ_obj2nid = crypto.get_function[Int32]("OBJ_obj2nid")
        self.OBJ_nid2sn = crypto.get_function[Int]("OBJ_nid2sn")
        self.OBJ_obj2txt = crypto.get_function[Int32]("OBJ_obj2txt")
        self.X509_NAME_entry_count = crypto.get_function[Int32]("X509_NAME_entry_count")
        self.X509_NAME_get_entry = crypto.get_function[Int]("X509_NAME_get_entry")
        self.X509_NAME_ENTRY_get_object = crypto.get_function[Int]("X509_NAME_ENTRY_get_object")
        self.BIO_free = crypto.get_function[Int32]("BIO_free")
        self.BIO_s_mem = crypto.get_function[Int]("BIO_s_mem")
        self.BIO_new = crypto.get_function[Int]("BIO_new")
        self.BIO_ctrl = crypto.get_function[Int]("BIO_ctrl")
        self.GENERAL_NAME_get0_value = crypto.get_function[Int]("GENERAL_NAME_get0_value")
        self.ASN1_STRING_length = crypto.get_function[Int32]("ASN1_STRING_length")
        self.ASN1_STRING_get0_data = crypto.get_function[Int]("ASN1_STRING_get0_data")
        self.GENERAL_NAMES_free = crypto.get_function[NoneType]("GENERAL_NAMES_free")
        self.X509_get_ext_d2i = crypto.get_function[Int]("X509_get_ext_d2i")
        self.OPENSSL_sk_num = crypto.get_function[Int32]("OPENSSL_sk_num")
        self.OPENSSL_sk_value = crypto.get_function[Int]("OPENSSL_sk_value")
        self.X509_digest = crypto.get_function[Int32]("X509_digest")
        self.EVP_sha256 = crypto.get_function[Int]("EVP_sha256")
        self.X509_get_subject_name = crypto.get_function[Int]("X509_get_subject_name")
        self.X509_get_issuer_name = crypto.get_function[Int]("X509_get_issuer_name")
        self.X509_get0_notBefore = crypto.get_function[Int]("X509_get0_notBefore")
        self.X509_get0_notAfter = crypto.get_function[Int]("X509_get0_notAfter")


def _load_api() raises -> _API:
    return _API()


def _text(address: Int, length: Int32) raises -> String:
    if length == 0:
        return ""
    if not address or length < 0:
        raise Error("ERR_TLS_CERTIFICATE: Invalid attribute")
    # The certificate supplies the field address and length during decoding.
    var bytes = Pointer[UInt8, ImmUnsafeAnyOrigin](unsafe_from_address=address)
    return String(from_utf8_lossy=Span[UInt8, ImmUnsafeAnyOrigin](unsafe_ptr=bytes, length=Int(length)))


def _quoted(text: String, alternative: Bool = False) -> String:
    var result = List[UInt8](capacity=text.byte_length() + 2)
    result.append(34)
    var hex = "0123456789abcdef".as_bytes()
    for value in text.as_bytes():
        if value == 34 or value == 92:
            result.append(92)
            result.append(value)
        elif value < 32 or (alternative and (value == 44 or value == 127)):
            result.extend("\\u00".as_bytes())
            result.append(hex[Int(value >> 4)])
            result.append(hex[Int(value & 15)])
        else:
            result.append(value)
    result.append(34)
    if alternative and len(result) == text.byte_length() + 2:
        return text.copy()
    # Escaping adds only ASCII around complete UTF-8 text.
    return String(unsafe_from_utf8=result)


def _attribute(lib: OwnedDLHandle, entry: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var release = api.CRYPTO_free
    var data = api.X509_NAME_ENTRY_get_data
    var utf8 = api.ASN1_STRING_to_UTF8
    var address = 0
    var length = utf8(Pointer(to=address), data(entry))
    try:
        return _quoted(_text(address, length))
    finally:
        if address:
            release(address, Int(0), Int32(0))


def _key(lib: OwnedDLHandle, obj: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var number = api.OBJ_obj2nid
    var short = api.OBJ_nid2sn
    var id = number(obj)
    if id:
        var name = short(id)
        if name:
            return copied(name)
    var convert = api.OBJ_obj2txt
    var needed = convert(Int(0), Int32(0), obj, Int32(1))
    if needed <= 0 or needed == 2147483647:
        raise Error("ERR_TLS_CERTIFICATE: Missing attribute identifier")
    var result = List[UInt8](length=Int(needed) + 1, fill=0)
    # OpenSSL needs the address of result for the call.
    if convert(result.unsafe_ptr(), needed + 1, obj, Int32(1)) != needed:
        raise Error("ERR_TLS_CERTIFICATE: Invalid attribute identifier")
    return String(from_utf8_lossy=Span(result)[:Int(needed)])


def _name(lib: OwnedDLHandle, source: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var count = api.X509_NAME_entry_count
    var get = api.X509_NAME_get_entry
    var obj = api.X509_NAME_ENTRY_get_object
    var groups = Dict[String, List[String]]()
    for i in range(Int(count(source))):
        var entry = get(source, Int32(i))
        var key = _key(lib, obj(entry))
        if key not in groups:
            groups[key] = List[String]()
        groups[key].append(_attribute(lib, entry))
    var result = String("{")
    for key in groups:
        if result != "{":
            result += ","
        result += _quoted(key) + ":"
        ref group = groups[key]
        if len(group) == 1:
            result += group[0]
        else:
            result += "["
            for i in range(len(group)):
                if i:
                    result += ","
                result += group[i]
            result += "]"
    return result + "}"


# A print operation writes into a local memory BIO. No reference to the
# certificate or to the BIO's internal bytes leaves this function.
def _print(lib: OwnedDLHandle, operation: String, value: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var release = api.BIO_free
    var render = api.ASN1_TIME_print if operation == "ASN1_TIME_print" else api.GENERAL_NAME_print
    var memory = api.BIO_s_mem
    var create = api.BIO_new
    var control = api.BIO_ctrl
    var bio = create(memory())
    if not bio:
        raise Error("ERR_TLS_CERTIFICATE: BIO_new")
    try:
        if render(bio, value) != 1:
            raise Error(String("ERR_TLS_CERTIFICATE: ", operation))
        var address = 0
        var size = control(bio, Int32(3), Int(0), Pointer(to=address))
        if size < 0 or size > 2147483647:
            raise Error("ERR_TLS_CERTIFICATE: Invalid field size")
        return _text(address, Int32(size))
    finally:
        _ = release(bio)


def _label(lib: OwnedDLHandle, entry: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var get = api.GENERAL_NAME_get0_value
    var kind = Int32(-1)
    var value = get(entry, Pointer(to=kind))
    if kind == 1 or kind == 2 or kind == 6:
        var count = api.ASN1_STRING_length
        var data = api.ASN1_STRING_get0_data
        var label = String("email:" if kind == 1 else "DNS:" if kind == 2 else "URI:")
        return label + _quoted(_text(data(value), count(value)), True)
    var text = _print(lib, "GENERAL_NAME_print", entry)
    if kind == 7:
        return text^
    return _quoted(text, True)


def _names(lib: OwnedDLHandle, cert: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var free = api.GENERAL_NAMES_free
    var read = api.X509_get_ext_d2i
    var count = api.OPENSSL_sk_num
    var get = api.OPENSSL_sk_value
    var critical = Int32(0)
    var names = read(cert, Int32(85), Pointer(to=critical), Int(0))
    if not names:
        if critical != -1:
            raise Error("ERR_TLS_CERTIFICATE: Malformed alternative names")
        return ""
    try:
        var result = String()
        for i in range(Int(count(names))):
            if i:
                result += ", "
            result += _label(lib, get(names, Int32(i)))
        return result^
    finally:
        free(names)


def _fingerprint(lib: OwnedDLHandle, cert: Int) raises -> String:
    ref api = once["tls_peer"](_load_api)[]
    var digest = api.X509_digest
    var sha = api.EVP_sha256
    var data = Array[UInt8, 64](fill=0)
    var written = UInt32(0)
    # OpenSSL needs the address of data for the call.
    if digest(cert, sha(), data.unsafe_ptr(), Pointer(to=written)) != 1 or written != 32:
        raise Error("ERR_TLS_CERTIFICATE: X509_digest")
    var digits = "0123456789ABCDEF".as_bytes()
    var result = List[UInt8](capacity=95)
    for i in range(32):
        if i:
            result.append(58)
        result.append(digits[Int(data[i] >> 4)])
        result.append(digits[Int(data[i] & 15)])
    return String(unsafe_from_utf8=result)


def certificate(lib: OwnedDLHandle, cert: Int) raises -> List[String]:
    ref api = once["tls_peer"](_load_api)[]
    clear_errors(lib)
    var subject = api.X509_get_subject_name
    var issuer = api.X509_get_issuer_name
    var start = api.X509_get0_notBefore
    var end = api.X509_get0_notAfter
    return [
        _name(lib, subject(cert)), _name(lib, issuer(cert)), _names(lib, cert),
        _print(lib, "ASN1_TIME_print", start(cert)), _print(lib, "ASN1_TIME_print", end(cert)),
        _fingerprint(lib, cert),
    ]
