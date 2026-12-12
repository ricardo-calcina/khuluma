"""Shared input format so both experiments can use the same fixture."""

import wave

RATE = 16000


def read_pcm(path):
    with wave.open(str(path), "rb") as wav:
        if (wav.getframerate(), wav.getnchannels(), wav.getsampwidth()) != (RATE, 1, 2):
            raise ValueError("Expected 16 kHz mono 16-bit PCM WAV")
        frames = wav.getnframes()
        data = wav.readframes(frames)
        if not data or len(data) != frames * 2:
            raise ValueError("Empty or truncated WAV")
        return data
