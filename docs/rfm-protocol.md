# RFM protocol extension

RFM exposes host files and directories through the Swift DriveWire engine.
It is an extension to DriveWire, not a requirement of every DriveWire server.
This reference describes the current implementation in
[DriveWireHost+RFM.swift](../swift/DriveWire/Model/DriveWireHost+RFM.swift).

## Framing

Each request begins with `D6` (OP_RFM), followed by a one-byte sub-operation.
The tables below describe bytes after that prefix. Integers are unsigned and
big-endian. `path` is a one-byte guest-selected open-path number. Pathnames are
ASCII terminated by CR (`0D`); the parser masks their high bits. A status reply
is one byte, with zero meaning success. There is no checksum in this envelope.

Do not infer reply sizes from OS-9 register sizes or send an extra acknowledgement.
File reads return status, count and data; file writes return one completion status byte.

## Path operations

| Sub-operation | Legacy request payload | Reply |
| --- | --- | --- |
| `01` CREATE | path, PID, directory-owner PID, mode, pathname CR | status |
| `02` OPEN | path, PID, directory-owner PID, mode, pathname CR | status |
| `03` MAKDIR | path, PID, directory-owner PID, mode, pathname CR | status |
| `04` CHGDIR | path, PID, directory-owner PID, mode, pathname CR | status |
| `05` DELETE | path, PID, directory-owner PID, mode, pathname CR | status |

Each header field is one byte. Legacy requests track data and execution
directories separately. Mode bits `24` (hex) select execution context; ordinary
data operations use the data context. Directory mode includes bit `80`.

Sub-operations `11` through `15` perform the same five operations using an
explicit directory context. Their payload is:

```text
path(1), PID(1), directory cookie(3), mode(1), pathname CR
```

An absolute pathname does not require a cookie. Relative names require a valid
nonzero cookie; a missing or retired cookie returns 216, without falling back to
PID-based state. Successful context CHGDIR (`14`) returns status zero followed
by a three-byte cookie. Failure returns only the status. Cookies are opaque host
identities, not disk sector addresses, and are invalidated when RFM state resets.

The configured RFM root contains device directories: `/DD/CMDS` refers to
`<root>/DD/CMDS`. Parent traversal is bounded at the selected device root.
OS-9 multi-dot components are supported (`...` means two parent references).
Host permissions still apply. These pathname rules are not a claim of a secure
filesystem sandbox against host symlinks or concurrent host changes.

## Open-path operations

| Sub-operation | Request payload | Reply |
| --- | --- | --- |
| `06` SEEK | path, position(4) | status |
| `07` READ | path, maximum count(2) | status(1), actual count(2), then bytes |
| `08` WRITE | path, count(2), bytes | status |
| `09` READLN | path, maximum count(2) | status(1), actual count(2), then bytes |
| `0A` WRITLN | path, count(2), bytes | status |
| `0B` GETSTT | path, status code, code-specific payload | see below |
| `0C` SETSTT | path, status code, code-specific payload | see below |
| `0D` CLOSE | path | status |

READ and READLN return a status byte followed by a **two-byte** count. Success
is zero; EOF is 211, invalid paths are 201 and host read failures are 245.
Error replies always carry a zero count. Zero-length reads succeed. The logical
cursor controls subsequent reads and writes, including seek followed by write.
READLN ends at CR or LF and returns CR as the terminator. WRITLN converts its
first CR to host LF and ignores the remaining bytes in that declared payload.
WRITLN also stops at `FF` padding. WRITE is binary. WRITE and WRITLN return status zero after success, 201 for an invalid path,
203 for denied native access or 246 for a host write failure. Invalid writes
never fall back to another open descriptor.
CLOSE releases the selected descriptor and host file handle.

## GETSTT and SETSTT

| GETSTT code | Extra request bytes | Reply |
| --- | --- | --- |
| `02` SS.Size | none | size(4), no leading status |
| `05` SS.Pos | none | position(4), no leading status |
| `06` SS.EOF | none | 0 if not EOF, otherwise 211 |
| `0F` SS.FD | requested count(2) | synthesized FD bytes, capped at 256; no leading status |
| `20` SS.FDInf | ID high byte, length byte, ID middle byte, ID low byte | 256 synthesized FD bytes; length byte is currently ignored |
| `2D` SS.Rename probe | none | 0 for an open path, 201 otherwise |
| `2E` SS.ReadDir | wait for ready status, then result size(2) | result status and, only on success, the record |

Unknown GETSTT codes currently produce no reply. SS.Size/SS.Pos return zero
for an unknown path; SS.EOF returns 211. SS.FD returns zero bytes of the requested
length for an unknown path. These are implementation limitations, not generalized
OS-9 error guarantees.

SETSTT always returns one status byte. Supported payloads after path/code:

| SETSTT code | Extra request bytes | Effect |
| --- | --- | --- |
| `02` SS.Size | size(4) | resize a writable regular file; preserve the logical cursor |
| `1C` SS.Attr | attributes(4) | set host owner/group/other permissions |
| `2D` SS.Rename | two zero-padded 30-byte basenames | rename within the opened directory |

SS.Size extends with zero bytes or discards data beyond a shortened EOF.
SS.Attr uses read=1, write=2, execute=4 in nibbles at bits 0, 4 and 8 for
owner/group/public (mask `0777` hex). Directory identity is bit `8000` hex;
it must match the existing host type. Other bits return 225. This format is
independent of the legacy eight-bit attribute field in synthesized FD sectors.
The host performs chmod using its server account; guest owner IDs are not
mapped to host users. Directory/file type conversion is unsupported. Windows
hosts return 208 for POSIX attribute changes; size changes remain supported.
Invalid paths return 201; a readonly resize returns 203; host resize failures
return 246 and attribute failures return 214. Unknown setters return 208.
See [SS.Rename](rfm-rename.md) for validation and directory-cookie behavior.

[SS.ReadDir](rfm-readdir.md) returns 32-byte name/ID records or 45-byte records
with metadata. Its ready handshake is mandatory; send the result size only after
status zero. It shares the directory cursor with READ and SEEK; SEEK zero rewinds.

Legacy directory READ exposes synthesized 32-byte entries: 29 name bytes (high
bit set on the last character), then a three-byte opaque ID. SS.FDInf uses that
ID to obtain host metadata. An FD contains attributes, owner, modification date,
link count, size and creation date in OS-9 layout, followed by zero segment data.
No physical allocation map is available through RFM.

## Receive boundaries and errors

The guest receives READ/READLN counts separately from their payloads, context
CHGDIR status separately from its cookie, and ReadDir status separately from its
record. The portable serial transport paces these boundaries for bitbanger
receivers. TCP carries the same bytes without that transport delay.

Relevant status values include 201 (bad path), 211 (EOF), 214 (access/mode
failure), 215 (invalid request or legacy nonempty directory, depending on operation),
216 (missing path/context), and 218 (rename destination exists). Consult the
specific operation rather than assuming every host error is distinguishable.

The protocol is exercised in
[DriveWireTests.swift](../swift/DriveWireTests/DriveWireTests.swift) and the
[serial integration test](../scripts/test-serial-server.py). For current server
configuration and serial behavior, see the [desktop guide](../desktop/README.md).


## Native context access and status-bearing reads

Context OPEN/CREATE (`12`/`11`) use native access bits: 01 read, 02 write,
04 execute, 40 exclusive/nonshareable and 80 directory. Mode zero on a regular
file supports metadata without opening a read handle; reads/writes are denied.
Host read, write and execute permissions apply to requested access. Exclusive
opens and DELETE protection compare file identities, including hard-link aliases,
within the connection. Conflicts return 253.

Context CREATE truncates existing regular files by default. Bit 10 requests
exclusive creation (218 if the name exists); bit 20 preserves contents and
positions the logical cursor at EOF. Legacy CREATE keeps its existing behavior.

The existing READ/READLN (07/09) and WRITE/WRITLN (08/0A) operations use the
status replies above; no new sub-operation numbers are allocated. Clients must
consume these status bytes. Earlier count-only read and unacknowledged write
framing is no longer supported, so update guest and server together.


Context MAKDIR (`13`) creates one leaf directory. Existing entries return 218;
missing parents fail with 216. It allocates no persistent open path. Legacy
MAKDIR (`03`) retains its historical intermediate-directory behavior. New clients
can create parents explicitly, one leaf at a time.

CREATE framing remains unchanged. A client can apply initial size and explicit
permissions through SS.Size/SS.Attr after CREATE. Request write access while
initially sizing, then enforce the caller's final access locally or reopen with
that access. Apply permissions after sizing. Metadata changes and creation are
separate operations; an error in a later step can leave a created/truncated
entry. No new read/write or path-operation opcodes are allocated.


Context DELETE (`15`) uses mode bit `80` to select directory deletion. With
that bit clear, directories are refused (214); with it set, regular files and
directory symlinks are refused (214). Directory requests remove only empty
directories (238 otherwise). Open targets remain protected with 253. Device
root entries are refused regardless of type/mode. Clients perform any recursive
walk themselves and must close a directory's open paths before deleting it.
Legacy DELETE (`05`) retains its former file/empty-directory behavior, including
its historical 215 reply for a nonempty directory.
No opcode or reply framing changes are involved.
