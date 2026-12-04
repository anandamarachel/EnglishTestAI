"""Run the FastAPI server with SelectorEventLoop on Windows (required by psycopg async)."""

import asyncio
import os
import sys
from pathlib import Path

import uvicorn

ROOT = str(Path(__file__).resolve().parents[1])
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)


def main() -> None:
    host = os.environ.get("API_BIND", "0.0.0.0")
    port = int(os.environ.get("API_PORT", "8000"))
    config = uvicorn.Config("app.main:app", host=host, port=port, log_level="info")
    server = uvicorn.Server(config)
    if sys.platform == "win32":
        asyncio.run(server.serve(), loop_factory=asyncio.SelectorEventLoop)
    else:
        asyncio.run(server.serve())


if __name__ == "__main__":
    main()
