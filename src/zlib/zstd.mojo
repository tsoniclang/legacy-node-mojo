from ..system.libraries import ZSTD
from std.ffi import OwnedDLHandle, RTLD
from ..system.loader import service
from ..text.cstring import copied
from ..streams.input import CodecInput


@fieldwise_init
struct ZstdBuffer(Movable):
    var ptr: Int
    var size: Int
    var pos: Int


def _open() raises -> OwnedDLHandle:
    var owner: OwnedDLHandle
    try:
        owner = OwnedDLHandle(ZSTD, RTLD.NOW | RTLD.NODELETE)
    except:
        raise Error(String("Zstd requires ", ZSTD))
    return owner^


def _handle() raises -> ref[ImmUntrackedOrigin] OwnedDLHandle:
    return service["zstd_handle"](_open)[]


comptime _Call[R: TrivialRegisterPassable] = type_of(_handle().get_function[R](""))


struct _Calls(Movable):
    var ZSTD_createDCtx: _Call[Int]
    var ZSTD_createCCtx: _Call[Int]
    var ZSTD_freeDCtx: _Call[Int]
    var ZSTD_freeCCtx: _Call[Int]
    var ZSTD_CCtx_setParameter: _Call[Int]
    var ZSTD_isError: _Call[Int32]
    var ZSTD_getErrorName: _Call[Int]
    var ZSTD_decompressStream: _Call[Int]
    var ZSTD_compressStream2: _Call[Int]

    def __init__(out self) raises:
        ref lib = _handle()
        self.ZSTD_createDCtx = lib.get_function[Int]("ZSTD_createDCtx")
        self.ZSTD_createCCtx = lib.get_function[Int]("ZSTD_createCCtx")
        self.ZSTD_freeDCtx = lib.get_function[Int]("ZSTD_freeDCtx")
        self.ZSTD_freeCCtx = lib.get_function[Int]("ZSTD_freeCCtx")
        self.ZSTD_CCtx_setParameter = lib.get_function[Int]("ZSTD_CCtx_setParameter")
        self.ZSTD_isError = lib.get_function[Int32]("ZSTD_isError")
        self.ZSTD_getErrorName = lib.get_function[Int]("ZSTD_getErrorName")
        self.ZSTD_decompressStream = lib.get_function[Int]("ZSTD_decompressStream")
        self.ZSTD_compressStream2 = lib.get_function[Int]("ZSTD_compressStream2")


def _load() raises -> _Calls:
    return _Calls()


struct ZstdCodec(Movable):
    var calls: Pointer[_Calls, ImmUntrackedOrigin]
    var state: Int
    var chunk: Int
    var input: CodecInput
    var decompress: Bool
    # Between frames, keep at most the four-byte magic across writes.
    # A negative count means the decoder is inside a frame.
    var prefix: Array[UInt8, 4]
    var count: Int

    def __init__(out self, decompress: Bool, level: Optional[Int32], chunkSize: UInt32) raises:
        if chunkSize == 0:
            raise Error("Invalid Zstd chunk size")
        var calls = service["zstd"](_load)
        var state: Int
        if decompress:
            var create = calls[].ZSTD_createDCtx
            state = create()
            if not state:
                raise Error("Cannot allocate Zstd decoder")
        else:
            var create = calls[].ZSTD_createCCtx
            state = create()
            if not state:
                raise Error("Cannot allocate Zstd encoder")
        self.calls = calls
        self.state = state
        self.chunk = Int(chunkSize)
        self.input = CodecInput()
        self.decompress = decompress
        self.prefix = Array[UInt8, 4](fill=0)
        self.count = -1
        if not decompress:
            self._configure(level)

    def __deinit__(deinit self):
        if not self.state:
            return
        if self.decompress:
            var release = self.calls[].ZSTD_freeDCtx
            _ = release(self.state)
        else:
            var release = self.calls[].ZSTD_freeCCtx
            _ = release(self.state)

    def _configure(mut self, level: Optional[Int32]) raises:
        if not level:
            return
        var set_parameter = self.calls[].ZSTD_CCtx_setParameter
        var result = set_parameter(self.state, Int32(100), level.value())
        if not self._is_error(result):
            return
        var message = self._error(result)
        var release = self.calls[].ZSTD_freeCCtx
        _ = release(self.state)
        self.state = 0
        raise Error(message)

    def _is_error(self, code: Int) raises -> Bool:
        var is_error = self.calls[].ZSTD_isError
        return is_error(code) != 0

    def _error(self, code: Int) raises -> String:
        var get_name = self.calls[].ZSTD_getErrorName
        var address = get_name(code)
        return String("ZSTD_error: ", copied(address))

    def pull(mut self, data: Span[UInt8, _]) raises -> Optional[List[UInt8]]:
        if not self.input.ready():
            return None
        # The codec writes into reserved storage and only the filled bytes are read.
        var buffer = List[UInt8](unsafe_uninit_length=self.chunk)
        while True:
            ref input = self.input
            var header = self.count >= 0
            if header:
                while self.count < 4 and input.offset < len(data):
                    self.prefix[self.count] = data[input.offset]
                    self.count += 1
                    input.offset += 1
                if self.count < 4:
                    input.consumed(input.final)
                    return None
                var magic = UInt32(0)
                for i in range(4):
                    magic |= UInt32(self.prefix[i]) << UInt32(8 * i)
                if magic != 0xFD2FB528 and (magic & 0xFFFFFFF0) != 0x184D2A50:
                    input.consumed(True)
                    return None
                self.count = -1
            var available = len(data) - input.offset
            var source = data.unsafe_ptr().unsafe_offset(input.offset)
            var incoming = ZstdBuffer(Int(source), available, 0)
            if header:
                incoming = ZstdBuffer(Int(self.prefix.unsafe_ptr()), 4, 0)
            var outgoing = ZstdBuffer(Int(buffer.unsafe_ptr()), self.chunk, 0)
            var result: Int
            if self.decompress:
                var read = self.calls[].ZSTD_decompressStream
                result = read(self.state, Pointer(to=outgoing), Pointer(to=incoming))
            else:
                var write = self.calls[].ZSTD_compressStream2
                var directive = Int32(2 if input.final else 0)
                result = write(self.state, Pointer(to=outgoing), Pointer(to=incoming), directive)
            if self._is_error(result):
                raise Error(self._error(result))
            if header:
                if incoming.pos != 4 or outgoing.pos != 0:
                    raise Error("Zstd did not consume the frame header")
                continue
            input.offset += incoming.pos
            if self.decompress and result == 0:
                self.count = 0
            var written = outgoing.pos
            if incoming.pos == available:
                if result == 0 or (not input.final and written < self.chunk):
                    input.consumed(input.final)
                elif input.final and self.decompress and written < self.chunk:
                    raise Error("Z_BUF_ERROR: unexpected end of file")
            if written:
                buffer.shrink(written)
                return buffer^
            if not input.pending:
                return None
            if not incoming.pos:
                raise Error("Zstd made no progress")
