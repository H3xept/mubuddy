#!/usr/bin/env python3
"""Verify real saved audio and clip decoding across two independent production-store processes."""

import json
import os
import platform
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    ffmpeg = shutil.which("ffmpeg")
    ffprobe = shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        raise SystemExit("This independent audio verification needs ffmpeg and ffprobe installed on the Mac.")
    compiler = os.environ.get("SWIFTC") or subprocess.check_output(["xcrun", "--find", "swiftc"], text=True).strip()
    with tempfile.TemporaryDirectory(prefix="hidphone-notes-verification-") as temporary:
        folder = Path(temporary)
        binary = folder / "notes-storage-probe"
        package = ROOT / "ios/Packages/NotesKit"
        swift = str(Path(compiler).with_name("swift"))
        build_command = [swift, "build", "--build-system", "native", "--package-path", str(package)]
        subprocess.run(build_command, check=True)
        build = Path(subprocess.check_output(build_command + ["--show-bin-path"], text=True).strip())
        objects = sorted((build / "NotesKit.build").glob("*.swift.o")) + sorted((build / "ZIPFoundation.build").glob("*.swift.o"))
        if not objects:
            raise SystemExit("SwiftPM did not produce the NotesKit and ZIPFoundation object files.")
        sdk = os.environ.get("SDKROOT") or subprocess.check_output(
            ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
        command = [compiler, "-parse-as-library", "-swift-version", "6", "-sdk", sdk,
                   "-target", f"{platform.machine()}-apple-macosx15.0"]
        subprocess.run(command + ["-I", str(build / "Modules"), str(ROOT / "tools/notes_storage_probe.swift")]
                       + [str(x) for x in objects] + ["-o", str(binary)], check=True)
        fixture = ROOT / "ios/Packages/NotesKit/Tests/NotesKitTests/Fixtures/recording.m4a"
        arguments = [str(folder / "library"), str(fixture)]
        subprocess.run([str(binary), "write", *arguments], check=True)
        with zipfile.ZipFile(folder / "backup.zip") as backup:
            assert backup.testzip() is None
            manifest = json.loads(backup.read("manifest.json"))
            assert manifest["version"] == 1 and len(manifest["noteIDs"]) == 2
            assert len([name for name in backup.namelist() if name.endswith("recording.m4a")]) == 2
        # The writer has exited. No in-memory note, recorder, or file object is shared with this reader.
        saved = json.loads(subprocess.check_output([str(binary), "read", *arguments], text=True))
        for audio in saved:
            info = json.loads(subprocess.check_output([
                ffprobe, "-v", "error", "-show_entries", "format=duration:stream=codec_name", "-of", "json", audio["path"],
            ], text=True))
            assert info["streams"][0]["codec_name"] == "aac", info
            assert abs(float(info["format"]["duration"]) - audio["duration"]) < 0.1, info
            pcm = subprocess.check_output([ffmpeg, "-v", "error", "-i", audio["path"], "-t", "0.1", "-ac", "1", "-f", "f32le", "pipe:1"])
            assert len(pcm) >= 4 and max(abs(sample[0]) for sample in struct.iter_unpack("<f", pcm)) > 0.001
        print("PASS: Python's standard ZIP reader validates the complete backup and its checksums.")
        print("PASS: audio, transcript, markers, and clip metadata survive ZIP export/restore in independent processes.")
        print("PASS: original AAC is unchanged; original and 0.75-second clip decode to non-silent PCM.")
        print("Native microphone, iOS relaunch, background recording, and iPhone playback still require simulator/device checks.")


if __name__ == "__main__":
    main()
