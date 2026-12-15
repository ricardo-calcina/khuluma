import subprocess
import tempfile
import unittest
from pathlib import Path


class KhulumaReportTests(unittest.TestCase):
    def report(self, lines):
        tool = Path(__file__).resolve().parents[1] / "tools" / "khuluma-report.sh"
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "app.log"
            log.write_text("".join(f"[2026-12-12T10:00:00Z] {line}\n" for line in lines))
            return subprocess.check_output(["bash", str(tool), "--log", str(log)], text=True)

    def test_start_checks_pair_across_versions_and_exclude_preroll(self):
        start = "start: engine.start 50.0ms, hotkey→capturing 85.0ms"
        stop = "stop: record 1000ms, hotkey→first audio 180.0ms"
        result = self.report([
            "launch: Khuluma (build 586)", start, stop, start,
            "launch: Khuluma (build 588)", stop,
            start + ", hotkey→gate 2.5ms preroll_ms=250", stop,
            start + ", hotkey→gate 3.0ms", stop,
        ])
        for version in (586, 588):
            self.assertIn(f"{version}: hotkey to first audio median 180ms, p90 180ms (n=1)", result)
        self.assertIn("hotkey through start checks: median 3ms, p90 3ms (n=1)", result)

    def test_attempts_include_retry_cost_across_builds(self):
        take = "take: path=native outcome=delivered model=cohere-transcribe-2.0-nano state=warm "
        short = take + "live_window=short asr=300 total=500"
        result = self.report([
            "launch: Khuluma (build 573)", short,
            "launch: Khuluma (build 574)", short,
            "launch: Khuluma (build 580)",
            take + "live_window=retry asr=900 total=1200",
            short.replace("short", "normal"), short.replace("warm", "cold"),
            short.replace("delivered", "failed"), short.replace(" total=500", ""),
        ])
        self.assertIn("retries: 1/2 (50.0%)", result)
        self.assertIn("recognition including retries: median 600ms, p90 900ms (n=2)", result)
        self.assertIn("stop to delivery including retries: median 850ms, p90 1200ms (n=2)", result)

    def test_key_post_timings_exclude_missing_and_failed_events(self):
        result = self.report([
            "take: path=native outcome=delivered stop_to_paste_post=300 paste_to_send_post=151",
            "take: path=scribe outcome=delivered stop_to_paste_post=500",
            "take: path=native outcome=delivered",
            "take: path=native outcome=paste_failed stop_to_paste_post=900",
        ])
        self.assertIn("Stop to Cmd+V posted: median 400ms, p90 500ms (n=2)", result)
        self.assertIn("Cmd+V to send key posted: median 151ms, p90 151ms (n=1)", result)

    def test_nano_fast_is_separate_from_standard_on_the_same_build(self):
        base = "take: path=native outcome=delivered state=warm model=cohere-transcribe-2.0-nano"
        fast = base + "-fast"
        result = self.report([
            "launch: Khuluma (build 665, commit abc)",
            base + " live_window=short asr=420 total=800 stop_to_paste_post=490",
            fast + " live_window=short asr=80 total=400 stop_to_paste_post=100",
            fast + " live_window=retry asr=120 total=460",
            fast.replace("warm", "cold") + " asr=900 total=1300",
            fast.replace("delivered", "failed") + " asr=440 total=480",
            fast + " asr=9999",
            fast + "-other asr=1000 total=1300",
        ])
        normal, quick = result.split("Warm deliveries with Cohere Nano Fast selected")
        self.assertIn("665: n=1  recognition 420ms  stop to delivery 800ms  stop to Cmd+V 490ms (n=1)", normal)
        self.assertIn("retries: 0/1", normal)
        self.assertIn("665: n=2  recognition 100ms  stop to delivery 430ms  stop to Cmd+V 100ms (n=1)", quick)
        self.assertIn("retries: 1/2", quick)
        self.assertIn("recognition including retries: median 100ms", quick)

    def test_fast_only_window_is_recognised(self):
        result = self.report([
            "launch: Khuluma (build 665)",
            "take: path=native outcome=delivered state=warm model=cohere-transcribe-2.0-nano-fast "
            "live_window=short asr=123 total=456",
        ])
        self.assertIn("665: n=1  recognition 123ms  stop to delivery 456ms", result)
        self.assertNotIn("No qualifying deliveries", result)

    def test_no_measurements(self):
        result = self.report(["launch: Khuluma (build 580)"])
        self.assertIn("No qualifying deliveries", result)
        self.assertNotIn("retries: 0/0", result)


if __name__ == "__main__":
    unittest.main()
