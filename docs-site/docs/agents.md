# NetCrux for coding agents

NetCrux reads a hardware design the way Yosys elaborates it and answers
questions about its structure over the Model Context Protocol (MCP), so a
coding agent can ask what a cell is connected to without guessing from source.
Every answer is also a command, with the same output.

## What the server offers

The server is started with `netcrux mcp --root <project directory>`. It speaks
MCP over standard input and output, runs on your machine and opens no
listening socket. It writes nothing into your tree except the SVG file a
`render` call names and, from NetCrux 2.1, the one thing `add_note` is for: a
note file in the design's notes folder. Every path a tool receives, those
included, must
be inside `--root` (the working directory when omitted), and so must every file
a `.crux-project` manifest or a `.f` filelist names; a path outside it, a
symbolic link that leads outside it, or a network path is refused and never
opened.

Its only network traffic is a usage count: for each tool call, the tool's
name, its outcome and how long it took, never an argument, a path or a name
from your design. The count is sent only when usage sharing is on in the
NetCrux desktop app on that machine
(`Settings → Privacy → Send anonymous usage statistics`), and never when the
`CI` environment variable is set. See
[Updates, issues & privacy](user-guide/updates-and-feedback.md#usage-statistics).

Every tool takes `design`: Verilog, SystemVerilog or VHDL sources and `.f`
filelists, which NetCrux elaborates with the Yosys on `PATH`; or one Yosys JSON
netlist; or one `.crux-project` manifest. An optional `top` names the top
module.

| Tool | What it returns |
|---|---|
| `info` | The top module, the module count, the cells and named nets of each module, and the instances in pre-order |
| `search` | Cells, nets, ports or modules whose name contains the query (or matches a glob): path, module, type, width and location |
| `connections` | For a cell, each pin with its direction and net; for a net, the pins that drive it and the pins it drives. One step, inside the module that holds it |
| `render` | Writes an SVG file of the cones (`cone`), nets (`net`) and instances (`instance`) asked for, or of the whole top scope, drawn as the desktop app draws them, and returns the file written. Every cell, port, net and scope in the file is a `<g>` with `data-path`, `data-driver` and `data-model`, so the drawing reads back without its geometry. From NetCrux 2.1, `overlay` names an [overlay file](reference/overlay-format.md) whose marks are drawn too |
| `notes` | From NetCrux 2.1: the review notes kept beside the design, with their replies, whether each thread is resolved, and whether each note's element is still in the design |
| `add_note` | From NetCrux 2.1: writes a note on a cell or net (`target`), or a reply to a note (`reply_to`), into the design's notes folder, for a person to read in the NetCrux app; the answer names the file it wrote |

`add_note` writes only the design's [notes folder](reference/notes-format.md),
which must be inside `--root` like every path. Name yourself in `author`; the
note is otherwise unsigned. A note is a question or a finding for a person to
check, not a verdict. In NetCrux 2.1 the Pro command's server below does not
list `notes` and `add_note`; it runs both as commands, and the free
`netcrux mcp` serves them.

A `render` picture is for a person to look at beside the citation, not in its
place. The `render` command takes more options than the tool, such as the
cone's direction and depth and cell libraries for gate shapes: see
[The headless command line](cli/headless.md#render).

NetCrux Pro adds two, served by the Pro command, `netcrux_pro`. It is not part
of the desktop app: it comes in the Pro command-line archive on the
[download page](https://netcrux.app/download), next to the free one.

| Tool | What it returns |
|---|---|
| `cone` | The cells that drive a cell or net (`fanin`) or that it drives (`fanout`), with distance and location, nearest first |
| `trace_x` | One driver route back from a net to a structural source of X, why the walk stopped, and why the origin is one |

`trace_x` reads no waveform: what it names is a candidate for where an X comes
from, not a proven cause. Check it against the simulation. Both Pro tools need a
Pro license, read on every call from `--license-file`, then the
`NETCRUX_LICENSE_FILE` environment variable, then the organization's
`.crux-policy.json`, and checked offline. Below Pro each answers with a license
error and runs nothing; the other tools answer at every tier.

Each tool is also a command, with the same inputs as flags and the same output
with `--json`:

```
netcrux info rtl/top.sv rtl/alu.sv --json
netcrux search build/top.json fifo --kind cell --json
netcrux connections design.crux-project top.u_core.alu_y --json
netcrux render build/top.json --cone top.u_core.alu_y --svg alu_y.svg --json
netcrux notes design.crux-project --open --json
```

A tool's text is byte for byte what the command writes, so a script and an
agent read the same document.

## Register it with your agent

The `netcrux` command must be on the `PATH` of the program that starts the
server. The instructions below were checked against each host's own
documentation on 2026-11-24; hosts change, so check theirs if a step differs.
To use Pro, replace `netcrux` with `netcrux_pro`.

The command-line archives are on the [download page](https://netcrux.app/download):
one for the free command and one for the Pro command, each for macOS (Apple
silicon), Linux (x86_64) and Windows (x86_64). Unpack one and it holds `bin/`,
with the executable, and `lib/`, with the libraries it loads; put the `bin/`
folder on your `PATH`, or give its full path as the command.

=== "Claude Code"

    Add the server for the current project:

    ```
    claude mcp add --transport stdio netcrux -- netcrux mcp --root /path/to/project
    ```

    Everything after `--` is the command that starts the server. By default the
    entry is private to you and the project. To share it with your team, add
    `--scope project`, which writes `.mcp.json` in the project root:

    ```json
    {
      "mcpServers": {
        "netcrux": {
          "command": "netcrux",
          "args": ["mcp", "--root", "${CLAUDE_PROJECT_DIR:-.}"]
        }
      }
    }
    ```

    Claude Code asks each person to approve a project server the first time.
    Run `claude mcp list`, or `/mcp` inside Claude Code, to see that it
    connected.

=== "VS Code"

    With the EDACrux NetCrux extension installed, the extension registers the
    server with the editor for each workspace folder you open, with that folder
    as `--root`, and the editor asks you before it first runs. It needs a folder
    open in a trusted workspace. It finds the Pro command or `netcrux` through
    the extension's executable setting, then your `PATH`. Turn registration off
    with the extension's MCP registration setting, both in the editor's Settings
    under the NetCrux extension.

    The Pro tools need your license, and the server does not read the desktop
    app's activation. Put the path of your license file in the extension's
    license file setting, in the same place, and the extension starts the
    server with `NETCRUX_LICENSE_FILE` set to it; or set that variable in the
    environment VS Code starts with.

    Without the extension, add the server to `.vscode/mcp.json` in the
    workspace (VS Code's own file uses `servers`, not `mcpServers`):

    ```json
    {
      "servers": {
        "netcrux": {
          "type": "stdio",
          "command": "netcrux",
          "args": ["mcp", "--root", "${workspaceFolder}"]
        }
      }
    }
    ```

    Or run **MCP: Add Server** from the Command Palette and choose a command
    (stdio) server.

=== "Cursor"

    Create `.cursor/mcp.json` in the project (or `mcp.json` in `.cursor` in your
    home folder for every project):

    ```json
    {
      "mcpServers": {
        "netcrux": {
          "type": "stdio",
          "command": "netcrux",
          "args": ["mcp", "--root", "${workspaceFolder}"]
        }
      }
    }
    ```

    Then open **Customize** in the sidebar and confirm the server is enabled.
    If it does not connect, open the Output panel and choose "MCP Logs".

An editor that does not offer the registration API gets the same snippet from
the **Copy NetCrux MCP Server Configuration** command in the Command Palette.

## When an agent should call it

- The question is about structure: what a cell is connected to, what drives a
  net, where an instance sits in the hierarchy, what a module contains.
- The source cannot answer it, because generate blocks, parameters, `include`
  files or another language's generator (Amaranth, Chisel) decide what the
  design is. NetCrux answers from the elaborated design.

The agent should start with `info`, then `search` to find the full name of each
cell, net, port or module, then `connections`. Names are hierarchical,
dot-separated and rooted at the top module (`top.u_core.alu_y`), as `search`
returns them. Clock-domain crossings are LintCrux's to answer.

## Read the outcome first

Every answer is one JSON document. Its `outcome` is the authority: read the
`body` only when it is `completed`; on anything else, the error diagnostics say
what went wrong (for a Yosys failure, Yosys's own error line) and what to do.
The design fingerprint in the document tells two answers about the same design
apart from answers about different ones. A list that was cut says so
(`truncated`); narrow the query or raise `limit`.

## Cite with the link

Every cell, net and port carries a `location` with the file, the element and,
where the netlist records it, the `src` line that produced it. When the design
is one a link can open, the location also carries a `link`:

```
netcrux://open?file=%2Fwork%2Fbuild%2Ftop.json&net=top.u_core.alu_y
```

Tell the agent to cite every finding with its link. The link opens NetCrux on
that design with the cell or net selected and framed, so you can check the
answer in one click. The agent should copy links from the answer rather than
build them; where a link is `null`, it cites the `src` line instead. The forms
are described on the [agent link convention](https://edacrux.app/agent-links)
page.

### When the link is null

A link opens one file alone and names no top module, so it carries a design
only when that one file is the whole design:

- A Yosys JSON netlist gives links (for the cells and nets the schematic draws,
  when the netlist marks a top).
- One HDL source file gives links when you give no `top`, or the `top` Yosys
  picks for that file.
- Two or more source files, a filelist, or a `.crux-project` manifest of
  sources give `link: null`, as does one source file with another `top`.

The answer says so: it carries one `link.unavailable` warning that names the
reason and the fix. To get links, synthesize the design to a Yosys JSON netlist
and give that file, or give one source file and leave out `top`:

```bash
yosys -p 'read_verilog -sv a.sv b.sv; prep -top t; write_json design.json'
netcrux search design.json 'alu*' --glob --json
```

An answer is the elaborated design's, as Yosys wrote it. NetCrux adds no
interpretation of its own.
