import subprocess
import tempfile
import unittest
from pathlib import Path


class CohereReportTests(unittest.TestCase):
    def report(self, lines):
        tool = Path(__file__).resolve().parents[1] / "tools" / "khuluma-report.sh"
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "app.log"
            log.write_text("".join(f"[2026-12-12T10:00:00Z] {line}\n" for line in lines))
            return subprocess.check_output(["bash", str(tool), "--log", str(log)], text=True)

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

    def test_no_measurements(self):
        result = self.report(["launch: Khuluma (build 580)"])
        self.assertIn("No qualifying deliveries", result)
        self.assertNotIn("retries: 0/0", result)


if __name__ == "__main__":
    unittest.main()
