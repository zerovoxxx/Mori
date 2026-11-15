"""Loopback-only proxy fixtures. Run outside the measured Swift process."""
import asyncio
import json
import pathlib
import sys


async def handle(reader, writer, stall=False):
    try:
        request = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 5)
        if stall:
            await reader.read()  # A cancelled/timed-out client must close its socket.
        else:
            if request.startswith(b"GET "):
                body = b"ip=8.8.8.8\nloc=JP\n"
                writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: " + str(len(body)).encode() + b"\r\nConnection: close\r\n\r\n" + body)
            else:
                writer.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            await writer.drain()
    except (Exception, asyncio.CancelledError):
        pass
    finally:
        writer.close()
        try:
            await writer.wait_closed()
        except ConnectionError:
            pass


async def main():
    reject = await asyncio.start_server(handle, "127.0.0.1", 0)
    stall = await asyncio.start_server(lambda r, w: handle(r, w, True), "127.0.0.1", 0)
    path = pathlib.Path(sys.argv[1])
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps({"reject": reject.sockets[0].getsockname()[1],
                                     "stall": stall.sockets[0].getsockname()[1]}))
    temporary.replace(path)
    async with reject, stall:
        await asyncio.gather(reject.serve_forever(), stall.serve_forever())


asyncio.run(main())
