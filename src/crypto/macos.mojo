from std.ffi import external_call


def fill_random(to: Span[mut=True, UInt8, _]):
    if len(to):
        # arc4random_buf needs the address of to for the call.
        external_call["arc4random_buf", NoneType](to.unsafe_ptr(), len(to))
