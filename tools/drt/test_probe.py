"""ファイル名も含め、すべてテスト用に生成する。"""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile

import probe


def clip(path="", flags=0, name="sample"):
    return (f"<Element><Sm2TiVideoClip><Flags>{flags}</Flags><Name>{name}</Name>"
            f"<MediaFilePath>{path}</MediaFilePath></Sm2TiVideoClip></Element>")


def track(flags, clips):
    return (f"<Element><Sm2TiTrack><Flags>{flags}</Flags><Items>{clips}</Items>"
            "</Sm2TiTrack></Element>")


def timeline(tracks):
    return ("<Sm2SequenceContainer><ListMgt::Extra/><VideoTrackVec>" + tracks +
            "</VideoTrackVec></Sm2SequenceContainer>")


class ProbeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.drt = Path(temp.name) / "test-private.drt"
        self.xml = self.drt.with_suffix(".xml")

    def write(self, text):
        with ZipFile(self.drt, "w") as z:
            z.writestr("SeqContainer/sequence.xml", text)
            z.writestr("Other/unused.xml", "<MediaFilePath>/fake/a</MediaFilePath>")

    def run_cli(self):
        return subprocess.run([sys.executable, probe.__file__, self.drt],
                              capture_output=True, text=True)

    def test_distinct_paths_and_states(self):
        same = clip("/a/demo.svg")
        self.write(timeline(track(0, same * 2) + track(4, clip("/b/demo.svg")) +
                            track(2, same) + track(6, clip("/c/other.svg"))))
        result = probe.read_drt(self.drt)
        self.assertEqual(result.candidates, {"/a/demo.svg", "/b/demo.svg"})
        self.assertEqual(result.counts()["distinct_paths"], 3)
        self.assertEqual(result.counts()["repeat_references"], 2)
        self.assertEqual(result.clips, {"candidate": 3, "disabled": 2})

    def test_unresolved_and_unknown(self):
        self.write(timeline(track(0, clip(name="Fusion Generator") +
                                  clip("/a/clip", 1) + clip("relative")) +
                            track(9, clip("/a/unknown"))))
        result = probe.read_drt(self.drt)
        self.assertEqual(result.candidates, set())
        self.assertEqual(result.clips["unknown"], 2)
        self.assertEqual(result.unresolved["candidate"], 2)
        self.assertEqual(len(result.paths), 2)

    def test_xml_reference_and_disabled(self):
        self.write(timeline(track(4, clip("/x/ば ::.png")) +
                            track(6, clip("/x/muted.wav"))))
        self.xml.write_text("""
        <xmeml><sequence><media><video>
          <track><enabled>TRUE</enabled>
            <clipitem><enabled>TRUE</enabled><file id="a"/></clipitem>
            <clipitem><enabled>FALSE</enabled>
              <file id="b"><pathurl>file:///x/muted.wav</pathurl></file>
            </clipitem>
          </track>
          <track><enabled>FALSE</enabled>
            <clipitem><enabled>TRUE</enabled>
              <file id="a"><pathurl>file://localhost/x/ば%20::.png</pathurl></file>
            </clipitem>
            <clipitem><enabled>TRUE</enabled><file id="b"/></clipitem>
          </track>
        </video></media></sequence></xmeml>""")
        result = probe.report(self.drt, self.xml)
        self.assertEqual(result["candidate_path_differences"], 0)
        self.assertEqual(result["all_path_differences"], 0)
        self.assertEqual(result["xmeml"]["clips"]["disabled"], 3)
        self.write(timeline(track(0, clip("/x/muted.wav"))))
        result = probe.report(self.drt, self.xml)
        self.assertEqual(result["candidate_path_differences"], 2)
        self.assertEqual(result["all_path_differences"], 1)

    def test_cli_read_only_and_counts_only(self):
        self.write(timeline(track(0, clip("/x/private.png"))))
        before = self.drt.read_bytes()
        result = self.run_cli()
        self.assertEqual(result.returncode, 0)
        self.assertEqual(json.loads(result.stdout)["drt"]["candidate_paths"], 1)
        self.assertNotIn("private", result.stdout + result.stderr)
        self.assertEqual(before, self.drt.read_bytes())

    def test_bad_inputs_do_not_disclose_filename(self):
        self.drt.write_bytes(b"bad")
        result = self.run_cli()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("private", result.stderr)
        for invalid in ("<broken", "<other/>", timeline("")):
            self.write(invalid)
            self.assertNotEqual(self.run_cli().returncode, 0)

    def test_multiple_timelines_are_not_mixed(self):
        self.write(timeline(track(0, clip("/a"))))
        with ZipFile(self.drt, "a") as z:
            z.writestr("SeqContainer/second.xml", timeline(track(0, clip("/b"))))
        with self.assertRaises(ValueError):
            probe.read_drt(self.drt)


if __name__ == "__main__":
    unittest.main()
