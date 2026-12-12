"""Replay one 16 kHz mono 16-bit PCM WAV as realtime dictation to Mistral.

Requires Python 3.11+, websockets>=14 and MISTRAL_API_KEY. Uploads the
entire recording and may use paid credits. Use only approved test audio.
Final transcript goes to stdout. Timings in ms exclude connection setup.
"""

import argparse
import asyncio
import base64
import json
import os
import sys
import wave
from time import monotonic

from pcm import RATE, read_pcm

URL = ("wss://api.mistral.ai/v1/audio/transcriptions/realtime"
       "?model=voxtral-mini-transcribe-realtime-3")
CHUNK = RATE * 2 // 10  # 100 ms


async def replay(ws, pcm):
    if json.loads(await ws.recv())["type"] != "session.created":
        raise ValueError("Session refused")
    # Mistral's default input format is 16 kHz mono PCM signed little-endian.
    started = monotonic()

    async def send():
        for offset in range(0, len(pcm), CHUNK):
            chunk = pcm[offset:offset + CHUNK]
            due = started + (offset + len(chunk)) / (RATE * 2)
            await asyncio.sleep(max(0, due - monotonic()))
            await ws.send(json.dumps({
                "type": "input_audio.append",
                "audio": base64.b64encode(chunk).decode("ascii"),
            }))
        await ws.send(json.dumps({"type": "input_audio.end"}))
        return monotonic()

    first = None
    async with asyncio.TaskGroup() as group:
        sender = group.create_task(send())
        while True:
            event = json.loads(await ws.recv())
            if event["type"] == "error":
                raise ValueError("Rejected by Mistral")
            if event["type"] == "transcription.text.delta" and event["text"] and first is None:
                first = round((monotonic() - started) * 1000)
            if event["type"] == "transcription.done":
                if not sender.done() or not isinstance(event["text"], str):
                    raise ValueError("Invalid end of stream")
                return event["text"], first, round((monotonic() - sender.result()) * 1000)


async def run(connect, key, pcm):
    async with connect(URL, additional_headers={"Authorization": f"Bearer {key}"}) as ws:
        async with asyncio.timeout(len(pcm) / (RATE * 2) + 30):
            return await replay(ws, pcm)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("wav")
    parser.add_argument("--send-to-mistral", required=True, action="store_true",
                        help="Authorise this upload and any API charges")
    args = parser.parse_args()
    key = os.getenv("MISTRAL_API_KEY")
    if not key:
        parser.error("Set MISTRAL_API_KEY")
    try:
        pcm = read_pcm(args.wav)
    except (OSError, EOFError, ValueError, wave.Error) as exc:
        parser.error(f"Invalid WAV ({exc})")
    try:
        from websockets.asyncio.client import connect
    except ImportError:
        parser.error("Install websockets>=14 in an isolated environment")
    try:
        transcript, first, tail = asyncio.run(run(connect, key, pcm))
    except Exception as exc:
        # Never print provider payloads or request headers.
        parser.exit(1, f"Replay failed ({type(exc).__name__})\n")
    print(f"first_delta_ms={first} stop_to_done_ms={tail}", file=sys.stderr)
    print(transcript)


if __name__ == "__main__":
    main()
