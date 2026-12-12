"""Run offline with python3 -B -m unittest discover -s labs."""

import asyncio
import base64
import io
import json
import os
import unittest
import wave
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock, patch

import faster_whisper_batch as batch
import voxtral_inline as vox
from pcm import read_pcm


class AudioTests(unittest.TestCase):
    def test_wav(self):
        data = io.BytesIO()
        with wave.open(data, "wb") as wav:
            wav.setparams((1, 2, 16000, 0, "NONE", ""))
            wav.writeframes(b"\x01\x00" * 40)
        with patch("builtins.open", return_value=io.BytesIO(data.getvalue())):
            self.assertEqual(read_pcm("example.wav"), b"\x01\x00" * 40)
        with patch("builtins.open", return_value=io.BytesIO(data.getvalue()[:-1])):
            with self.assertRaises(ValueError):
                read_pcm("short.wav")

    def test_no_upload_by_default(self):
        with patch("sys.argv", ["lab", "take.wav"]), patch("sys.stderr", io.StringIO()):
            with self.assertRaises(SystemExit) as failure:
                vox.main()
            self.assertEqual(failure.exception.code, 2)


class ReplayTests(unittest.IsolatedAsyncioTestCase):
    async def test_replay(self):
        events = asyncio.Queue()
        events.put_nowait('{"type":"session.created"}')
        received = bytearray()

        async def send(message):
            event = json.loads(message)
            if event["type"] == "input_audio.append":
                received.extend(base64.b64decode(event["audio"]))
                events.put_nowait('{"type":"transcription.text.delta","text":"One"}')
            else:
                self.assertEqual(event["type"], "input_audio.end")
                events.put_nowait('{"type":"transcription.done","text":"One two."}')

        pcm = b"\x00\x10" * 1700
        transcript, first, tail = await asyncio.wait_for(
            vox.replay(SimpleNamespace(send=send, recv=events.get), pcm), 2)
        self.assertEqual(received, pcm)
        self.assertEqual(transcript, "One two.")
        self.assertGreaterEqual(first, 95)
        self.assertGreaterEqual(tail, 0)

    async def test_error_cancels_send(self):
        ws = AsyncMock()
        ws.recv.side_effect = ['{"type":"session.created"}', '{"type":"error"}']
        with self.assertRaises(ExceptionGroup):
            await vox.replay(ws, bytes(32000))
        ws.send.assert_not_called()


class BatchTests(unittest.TestCase):
    def test_subtitles(self):
        segments = iter([SimpleNamespace(start=0, end=1, text=" "),
                         SimpleNamespace(start=3599.9996, end=3601.2, text=" One\n two ")])
        txt, srt = batch.render(segments)
        self.assertEqual(txt, "One two\n")
        self.assertEqual(srt, "1\n01:00:00,000 --> 01:00:01,200\nOne two\n\n")

    @patch.object(Path, "is_file", return_value=True)
    def test_collision(self, _):
        with self.assertRaisesRegex(ValueError, "distinct"):
            batch.batch(Path("model"), Path("out"), [Path("A.wav"), Path("b/a.wav")])

    def test_missing_tokenizer(self):
        with patch.object(Path, "is_file", side_effect=[True, True, False]):
            with self.assertRaisesRegex(ValueError, "tokenizer"):
                batch.batch(Path("model"), Path("out"), [Path("a.wav")])

    def test_batch(self):
        whisper = MagicMock()
        model = whisper.WhisperModel.return_value
        model.transcribe.return_value = ([], None)
        with (
            patch.dict(os.environ),
            patch.dict("sys.modules", {"numpy": MagicMock(), "faster_whisper": whisper}),
            patch.object(Path, "is_file", return_value=True),
            patch.object(Path, "mkdir"),
            patch.object(Path, "open") as opened,
            patch.object(batch, "read_pcm", return_value=bytes(80)),
            patch("sys.stderr", io.StringIO()),
        ):
            batch.batch(Path("model"), Path("out"), [Path("a.wav"), Path("b.wav")])
            self.assertEqual(os.environ["HF_HUB_OFFLINE"], "1")
            whisper.WhisperModel.assert_called_once_with(
                str(Path("model").resolve()), device="cpu", compute_type="int8", local_files_only=True)
            self.assertEqual(model.transcribe.call_count, 2)
            self.assertEqual([call.args for call in opened.call_args_list], [("x",)] * 4)
