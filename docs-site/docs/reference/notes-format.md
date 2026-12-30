# Notes folder format

From NetCrux 2.1 a design can keep its [annotations](../annotations.md#folder) in a folder beside it instead of in the session. This page is the format of that folder, for anyone who reads or writes it with other tools.

## The folder {#folder}

The folder is named after the file the design was opened from, with `.netcrux-notes` added to the whole name:

| Opened from | Notes folder |
| --- | --- |
| `cpu.crux-project`, `cpu.netcrux-project` or `files.f` | `cpu.crux-project.netcrux-notes/`, and so on |
| A Yosys JSON netlist `top.json` | `top.json.netcrux-notes/` |
| Source files given directly | The first source that is not a Liberty library: `alu.v.netcrux-notes/` |

On the [headless command line](../cli/headless.md#notes), one `design` argument names the folder the same way; several name it after the first `.f` filelist among them, else the first source.

Each note is one file, `<id>.json`, directly in the folder. Other files, hidden files (names starting with `.`), subfolders and symbolic links are ignored. While NetCrux writes a note it uses a hidden temporary file in the same folder and renames it over the note, so a reader never sees half a note.

## A note file {#note}

UTF-8 JSON, with LF line ends, two spaces of indent, the keys of every object sorted, and one newline at the end. NetCrux always writes the same bytes for the same note, so a diff shows only what changed.

```json
{
  "author": "Ada",
  "created": "2026-12-29T21:00:00.000Z",
  "fingerprint": {
    "scheme": "netcrux-design-sha256/1",
    "value": "4f1c2e..."
  },
  "format": "netcrux-note/1",
  "id": "an-1798578000000-0",
  "replies": [
    {
      "author": "Ben",
      "text": "Checked: the carry is **unused**.",
      "time": "2026-12-30T09:15:30.250Z"
    }
  ],
  "resolved": false,
  "target": {
    "bit": 7,
    "id": "e_7_0",
    "kind": "net",
    "module": "top"
  },
  "text": "Is the carry used?",
  "title": "Carry out",
  "updated": "2026-12-29T21:05:00.000Z",
  "witness": {
    "facts": {
      "driver": "cell:u_inc.y:inc"
    }
  }
}
```

| Key | Always | Meaning |
| --- | --- | --- |
| `format` | yes | `netcrux-note/1`. A file with another value is not read. |
| `id` | yes | The note's id, which is also the file's name: a letter or digit, then letters, digits, `.`, `_` or `-`, at most 128 characters. |
| `target` | yes | The element: `kind` (`cell`, `port` for a cell pin, `boundaryPort`, `net` or `scope`), `id` (the cell's name, `cell:pin`, `port:name`, `e_<bit>_<n>` for a net, or a dotted scope path) and `module`, the module the element is in. A net note is on one Yosys bit, which `bit` repeats; it must match `id`. |
| `text` | yes | The note's body, Markdown; may be empty when there is a `title`. |
| `title` | no | A one-line title. |
| `author` | no | The name the note was signed with. |
| `created`, `updated` | yes | ISO-8601 times in UTC, to the millisecond. |
| `replies` | yes | The thread, oldest first: each `{"author", "text", "time"}`, `author` left out when unsigned. |
| `resolved` | yes | Whether the thread is resolved. |
| `fingerprint` | no | The design the note was written against, as the `design.fingerprint` of the headless command line's documents. |
| `witness` | no | What the element was when the note was written, as in the [session file](session-format.md#annotations). |
| `callout` | no | Where the note's callout sits: `labelDx`, `labelDy`, `collapsed`, each left out at its default. |
| `hidden` | no | `true` when the note is hidden from the schematic. |
| `session` | no | A note written in a collaborative session: `authorId`, `color`, `layer`, `layerLabel`. |

`fingerprint` is the value `netcrux notes` reports for the design given as the file that names the folder. For a design opened from its source files it leaves the top module out, so the same files are the same design whichever top the app picked.

## Files written by other tools {#other-tools}

NetCrux reads a note file in any JSON layout: other indents, unsorted keys and CRLF line ends are all read. It writes a file only when its note changes in NetCrux, so a note nobody touched keeps its bytes. When it does write one, it writes the layout above and keeps every key it does not know, at any level (a key a later version adds, or one your tool adds), as well as the exact text of every value the change left alone.

## Several writers {#writers}

NetCrux, `netcrux add-note` and a pull can all change a note file. Before NetCrux writes a note it checks that the file is still what it last read. If someone else changed it, NetCrux reads the folder again and applies its own change to the new version: replies from both are kept, and each key takes the value from whichever side changed it. A note that cannot be written (a read-only folder, a full disk) stays in the Annotations tab with a notice naming the file, and is written with the next change.

## A file NetCrux cannot read {#unreadable}

A file with git conflict markers (a line starting with `<<<<<<< `, `>>>>>>> `, or `=======` alone), broken JSON, a missing or wrong key, or an `id` that is not its file name is not a note. NetCrux names the file, the line where it can, and the reason, in the Annotations tab and in `netcrux notes`; the file is left exactly as it is, and NetCrux does not write over it or delete it.
