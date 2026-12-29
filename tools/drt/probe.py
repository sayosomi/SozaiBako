"""DRT と任意の xmeml を読み取り、パスを表示せず集計する調査用ツール。"""
import argparse
from collections import Counter
from dataclasses import dataclass, field
import json
import re
import sys
import unicodedata
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree as ET
from zipfile import BadZipFile, ZipFile
import zlib


MAX_XML = 32 * 1024 * 1024
# 手元の書き出しで比較する仮説。未知の値を有効扱いしない。
TRACK_STATE = {"0": "candidate", "4": "candidate", "2": "disabled", "6": "disabled"}


@dataclass
class Timeline:
    tracks: Counter = field(default_factory=Counter)
    clips: Counter = field(default_factory=Counter)
    paths: Counter = field(default_factory=Counter)
    candidates: set = field(default_factory=set)
    unresolved: Counter = field(default_factory=Counter)

    def add(self, state, path):
        self.clips[state] += 1
        if not path or not path.startswith("/"):
            self.unresolved[state] += 1
            return
        path = unicodedata.normalize("NFC", path)
        self.paths[path] += 1
        if state == "candidate":
            self.candidates.add(path)

    def counts(self):
        return {
            "tracks": self.tracks,
            "clips": self.clips,
            "without_path": self.unresolved,
            "distinct_paths": len(self.paths),
            "repeat_references": sum(self.paths.values()) - len(self.paths),
            "candidate_paths": len(self.candidates),
        }


def parse(stream, drt=False):
    raw = stream.read(MAX_XML + 1)
    if len(raw) > MAX_XML or b"<!ENTITY" in raw or b"\x00" in raw:
        raise ValueError
    if drt:
        # 一部の書き出しのタグ名だけを補正。パス内の「::」は保持する。
        raw = re.sub(rb"(<\/?)ListMgt::", rb"\1ListMgt__", raw)
    return ET.fromstring(raw)


def read_drt(source):
    with ZipFile(source, "r") as archive:
        members = [entry for entry in archive.infolist()
                   if re.fullmatch(r"SeqContainer/[^/]+\.xml", entry.filename)]
        if len(members) != 1:
            raise ValueError
        with archive.open(members[0]) as stream:
            root = parse(stream, drt=True)
    if root.tag != "Sm2SequenceContainer":
        raise ValueError
    result = Timeline()
    for kind in ("VideoTrackVec", "AudioTrackVec"):
        for track in root.findall(f"./{kind}/Element/Sm2TiTrack"):
            state = TRACK_STATE.get(track.findtext("Flags"), "unknown")
            result.tracks[state] += 1
            for clip in track.findall("./Items/Element/*"):
                known = (clip.tag in ("Sm2TiVideoClip", "Sm2TiAudioClip")
                         and clip.findtext("Flags") == "0")
                result.add(state if known else "unknown", clip.findtext("MediaFilePath"))
    if not result.tracks:
        raise ValueError
    return result


def read_xmeml(source):
    with open(source, "rb") as stream:
        root = parse(stream)
    if root.tag != "xmeml" or len(root.findall("sequence")) != 1:
        raise ValueError
    files = {}
    for item in root.iter("file"):
        url = item.findtext("pathurl")
        if url:
            parts = urlsplit(url)
            key = item.get("id")
            if not key or parts.scheme != "file" or parts.netloc not in ("", "localhost"):
                raise ValueError
            path = unquote(parts.path, errors="strict")
            if files.setdefault(key, path) != path:
                raise ValueError
    result = Timeline()
    for track in root.findall("./sequence/media/*/track"):
        state = {"TRUE": "candidate", "FALSE": "disabled"}.get(track.findtext("enabled"), "unknown")
        result.tracks[state] += 1
        for clip in track.findall("clipitem"):
            enabled = clip.findtext("enabled")
            status = {"TRUE": state, "FALSE": "disabled"}.get(enabled, "unknown")
            item = clip.find("file")
            result.add(status, files.get(item.get("id")) if item is not None else None)
    if not result.tracks:
        raise ValueError
    return result


def report(source, xml=None):
    drt = read_drt(source)
    output = {"drt": drt.counts()}
    if xml is not None:
        ref = read_xmeml(xml)
        output.update(
            xmeml=ref.counts(),
            all_path_differences=len(set(drt.paths) ^ set(ref.paths)),
            candidate_path_differences=len(drt.candidates ^ ref.candidates),
        )
    return output


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("drt")
    args.add_argument("--xml", help="比較するタイムライン XML（xmeml）")
    options = args.parse_args()
    try:
        print(json.dumps(report(options.drt, options.xml), indent=2))
    except (OSError, BadZipFile, ValueError, RuntimeError, ET.ParseError,
            LookupError, EOFError, zlib.error):
        print("集計できません。ファイル形式、サイズ、読み込み状態を確認してください。", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
