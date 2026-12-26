from ..system.libraries import BROTLIENC
from std.ffi import OwnedDLHandle, RTLD
from ..system.loader import service
from ..streams.input import CodecInput


def _open() raises -> OwnedDLHandle:
    var owner: OwnedDLHandle
    try:
        owner = OwnedDLHandle(BROTLIENC, RTLD.NOW | RTLD.NODELETE)
    except:
        raise Error(String("Brotli compression requires ", BROTLIENC))
    return owner^


def _handle() raises -> ref[ImmUntrackedOrigin] OwnedDLHandle:
    return service["brotli_encoder_handle"](_open)[]


comptime _Call[R: TrivialRegisterPassable] = type_of(_handle().get_function[R](""))


struct _Calls(Movable):
    var BrotliEncoderCreateInstance: _Call[Int]
    var BrotliEncoderSetParameter: _Call[Int32]
    var BrotliEncoderDestroyInstance: _Call[NoneType]
    var BrotliEncoderCompressStream: _Call[Int32]
    var BrotliEncoderIsFinished: _Call[Int32]

    def __init__(out self) raises:
        ref lib = _handle()
        self.BrotliEncoderCreateInstance = lib.get_function[Int]("BrotliEncoderCreateInstance")
        self.BrotliEncoderSetParameter = lib.get_function[Int32]("BrotliEncoderSetParameter")
        self.BrotliEncoderDestroyInstance = lib.get_function[NoneType]("BrotliEncoderDestroyInstance")
        self.BrotliEncoderCompressStream = lib.get_function[Int32]("BrotliEncoderCompressStream")
        self.BrotliEncoderIsFinished = lib.get_function[Int32]("BrotliEncoderIsFinished")


def _load() raises -> _Calls:
    return _Calls()


struct BrotliEncoder(Movable):
    var calls: Pointer[_Calls, ImmUntrackedOrigin]
    var state: Int
    var chunk: Int
    var input: CodecInput

    def __init__(
        out self,
        quality: Optional[Int32],
        mode: Optional[Int32],
        window: Optional[Int32],
        chunk: UInt32,
    ) raises:
        if chunk == 0:
            raise Error("ERR_OUT_OF_RANGE: Invalid Brotli chunk size")
        var calls = service["brotli_encoder"](_load)
        var create = calls[].BrotliEncoderCreateInstance
        var configure = calls[].BrotliEncoderSetParameter
        var destroy = calls[].BrotliEncoderDestroyInstance
        var state = create(Int(0), Int(0), Int(0))
        if not state:
            raise Error("Cannot allocate Brotli encoder")
        if quality:
            if configure(state, Int32(1), UInt32(quality.value())) == 0:
                destroy(state)
                raise Error("Invalid Brotli quality")
        if mode:
            if configure(state, Int32(0), UInt32(mode.value())) == 0:
                destroy(state)
                raise Error("Invalid Brotli mode")
        if window:
            if configure(state, Int32(2), UInt32(window.value())) == 0:
                destroy(state)
                raise Error("Invalid Brotli window")
        self.calls = calls
        self.state = state
        self.chunk = Int(chunk)
        self.input = CodecInput()

    def __deinit__(deinit self):
        var release = self.calls[].BrotliEncoderDestroyInstance
        release(self.state)

    def pull(mut self, data: Span[UInt8, _]) raises -> Optional[List[UInt8]]:
        if not self.input.ready():
            return None
        var compress = self.calls[].BrotliEncoderCompressStream
        var finished = self.calls[].BrotliEncoderIsFinished
        ref input = self.input
        var available = len(data) - input.offset
        # The codec writes into reserved storage and only the filled bytes are read.
        var source = data.unsafe_ptr().unsafe_offset(input.offset)
        var buffer = List[UInt8](unsafe_uninit_length=self.chunk)
        var room = self.chunk
        var dest = buffer.unsafe_ptr()
        var operation = Int32(0)
        if input.final:
            operation = Int32(2)
        var status = compress(self.state, operation, Pointer(to=available),
                              Pointer(to=source), Pointer(to=room),
                              Pointer(to=dest), Int(0))
        if status == 0:
            raise Error("Brotli compression failed")
        var written = self.chunk - room
        input.offset = len(data) - available
        if input.final:
            if finished(self.state) != 0:
                input.consumed(True)
        elif not available and room != 0:
            input.consumed(False)
        if not written:
            if input.pending:
                raise Error("Brotli encoder made no progress")
            return None
        buffer.shrink(written)
        return buffer^
