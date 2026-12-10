# Local notes

Notes is the app's opening tab. Recordings, written notes, transcripts, marked moments, and saved clips are stored in
`Application Support/Notes`, one UUID directory per note. `note.json` holds the text and metadata; `recording.m4a`
holds the audio. Writes are atomic, files use iOS Data Protection, and this directory is excluded from device backups.
Use the share sheet to export copies you want to keep elsewhere. Removing the app removes its local library.

The Notes and Connections tabs do not initialize the board or ask for Bluetooth access. Opening Agent, Status, or
Settings initializes the existing automation tools. The three bundle IDs are unchanged.

## User control and model independence

The product requirement is full access to the person's app-held device data, independent of our LLMs or backend.
People must be able to keep the originals, move their library, process it with their own tools or models, and
continue using the recorder and their saved data without an account with us or an AI subscription. Model-based
features can require a compatible model chosen by the person; they must not require our provider.

The current implementation stores original M4A audio and JSON metadata locally, shares audio, text, structured JSON,
and complete note/library ZIP backups, and offers user-selected webhooks and Shortcuts. Transcription uses Apple's on-device speech
recognition where available. Recorder data access does not require configuring a model. The automation settings
separately support configurable model endpoints; this does not yet provide a custom transcription integration.

The local library is excluded from device backups and removed when the app is uninstalled. Save a complete ZIP
backup somewhere you control before uninstalling. The file operations below are implemented and have host checks;
the iPhone screens, Files picker, and share sheet still need native device verification.

## Back up, restore, and delete

In Notes, open **Your data** → **Prepare library backup**, then **Save or share backup**. Choose Save to Files or
another destination in the share sheet. This backs up the active Notes library. Stop and save an active recording
before exporting or restoring. Individual notes also offer **Prepare complete note export** and a share action;
**Share structured data** exports JSON with ISO 8601 dates for use by other tools. Original M4A audio can be shared
on its own, and the complete ZIP can be passed to a tool or integration that accepts files. Webhooks still carry
JSON metadata only; they do not upload audio automatically.

ZIP backups are ordinary archives using [ZIPFoundation](https://github.com/weichsel/ZIPFoundation), pinned to
0.9.21. Media is streamed without re-encoding or loading the whole recording into memory. Each archive contains:

```text
manifest.json                  format: hidphone-notes, version: 1, noteIDs: [UUID, ...]
README.txt                     the format and restoration rules
notes/<UUID>/note.json          complete metadata, transcript segments, markers and source links
notes/<UUID>/note.txt           readable title, written notes, transcript and marked moments
notes/<UUID>/recording.m4a      original audio when the note has a recording
```

Backup `note.json` preserves the store's date precision: `createdAt` and `updatedAt` are numeric seconds since
2001-01-01T00:00:00Z. Other times and durations are seconds. `sourceNoteID` and `sourceStart` link clips to their
originals. A single-note export can reference an original outside that archive. No transcription is required to
back up raw audio. Connection settings, credentials, and Recently Deleted are excluded. Restore deleted notes first
if you want to include them. Automation history and screenshots have their separate export in Past Runs.

Choose **Restore a backup** to select the ZIP in Files. All files are validated and staged before notes are added.
Existing notes are never overwritten: conflicting IDs get new IDs, and links between imported originals and clips
are updated together. Original creation/update dates, text, transcript timings, and audio bytes are preserved.
An interrupted process can leave part of an import added; the source backup and all existing notes remain intact.
Restoring the same backup again adds another set of copies.

Restore checks CRCs, actual extracted sizes, UUIDs, and metadata. It rejects unexpected files, duplicate entries,
symlinks, and traversal paths. Version 1 supports up to 100,000 files, 64 GiB of total uncompressed data, and 16 MiB
per text/JSON file; exports use the same limits. Unsupported or damaged backups report an error instead of replacing
the library. Sufficient temporary storage is required to stage media.

**Delete note** moves the note and its audio to **Your data** → **Recently Deleted**. Restore brings both back;
**Delete permanently** asks for confirmation and removes that note's directory. Copies previously exported remain
where the person saved them. Deleting an original does not delete separately saved clips. Recently Deleted has no
automatic expiration. Capture, playback, editing, search, these data operations, and on-device transcription do not
need our account, backend, model credentials, or an AI subscription.

## Record and cut

1. Notes → Capture a thought starts recording after microphone permission, requested at this point.
2. Pause/resume as needed. Mark moment adds a timestamp; written notes can be added during recording.
3. Stop & save opens the saved note. Playback includes seeking and jumping to marked moments.
   Minimize keeps the recorder alive with a status/timer bar across tabs; use that bar to reopen it. Written notes
   and markers are checkpointed locally while recording. An interrupted save remains available to retry.
4. Make a clip selects a start and end, previews that range, and saves a separate M4A and library entry. The source
   recording is unchanged. Compatible AAC is preserved without another encode. Transcript segments and markers in
   the selected range get clip-relative timestamps.
5. Edit changes the title, notes, and transcript. Share as text exports a `.txt`; Audio exports the M4A.

Recording can continue in the background. An audio interruption pauses capture; the person chooses when to resume.
Microphone capture and the screen-broadcast extension are independent features.

## Transcribe

Create transcript is an explicit action on a saved recording. It uses Apple's Speech framework with
`requiresOnDeviceRecognition = true`, after checking `supportsOnDeviceRecognition` for the current locale. Audio
is never sent to a cloud transcription fallback. A device/language without on-device recognition shows an explanation;
recording, playback, clipping, and written notes remain available. Recognition has a two-minute processing timeout;
try a shorter clip when a recording cannot be processed. Long-recording accuracy and supported languages need device
testing. Editing transcript text clears its word timings, so a later clip does not copy incorrectly aligned text.

## Connections

Connections are destinations selected by the person, not background synchronization. Adding or editing a connection
makes no network request. Each send starts from one note, shows the destination and content, and requires Send note
or Run Shortcut. The app has no automatic send on record, save, clip, or transcription.

### URL / webhook

An HTTP POST sends JSON with this shape:

```json
{
  "version": 1,
  "event": "note.send",
  "note": {
    "id": "<UUID>",
    "title": "Meeting",
    "body": "The useful bits",
    "createdAt": "<ISO 8601 date>",
    "updatedAt": "<ISO 8601 date>",
    "audio": { "duration": 30, "waveform": [] },
    "transcript": { "text": "...", "segments": [] },
    "markers": []
  }
}
```

Optional fields are absent when not present on the note. Clip notes also include `sourceNoteID` and `sourceStart`.
The payload has audio metadata, not the audio file; share the M4A through the system share sheet when needed.
An optional Bearer token is kept in the iPhone's Keychain and added only to the Authorization header.

Internet endpoints require HTTPS. HTTP is allowed for localhost, `.local` hosts, private IPv4 addresses, and local
IPv6 addresses. Local network access is requested by iOS when a local destination is used. A 2xx status is success;
redirects are not followed, requests time out after 30 seconds, and the app does not retry automatically. The response
body is not loaded into memory. A failed send leaves the note in the library.

### iOS Shortcut

For incoming text, add HIDPhone's **Save a local note** action to a Shortcut. It accepts a title and text and saves a
note locally without sending it to a service. The library refreshes when the action runs or the app returns to the
foreground.

Enter the exact name of an existing Shortcut that accepts text. The app opens
`shortcuts://run-shortcut?name=<name>&input=text&text=<note text>`, with encoded parameters. Text contains the title,
written notes, transcript, and markers. The Shortcut decides what to do next. Very large inputs show an error and
can instead be exported as a text file through Share. Opening Shortcuts does not claim the Shortcut completed.

## Verification

NotesKit's 16 tests cover persistence across store instances, corrupt metadata, local URL validation, request payloads,
Shortcut encoding, timestamp retiming, exporting a real audio clip, complete library/selected-note round trips,
untranscribed audio, conflict and source-link remapping, corruption/path rejection, and recoverable deletion.
`tools/verify_notes_audio.py` independently reads a real backup with Python's standard ZIP reader, restores it in
a separate process, and decodes restored audio and a real clip with FFmpeg. `make ios-test` includes NotesKit before the
existing packages. `make ios-sim-build` and `make ios-build` compile the new screens with the app and both extensions.
Phone verification must cover microphone permission, pause/resume, background recording, an audio interruption,
on-device transcription, a playable exported clip, the share sheet, and a user-configured local webhook/Shortcut.
Also verify saving a full backup to Files, restoring it on a fresh installation and into a populated library,
sharing JSON/one-note archives, Recently Deleted, and the permanent-deletion confirmation.
