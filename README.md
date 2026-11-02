<div align="center">

<img src="https://devmatrix.dev/logo-readme.png" alt="DevMatrix" width="320" />

# DevMatrix for Claude Code

**Define the system. DevMatrix compiles it.**

[Website](https://devmatrix.dev) ·
[How it works](https://devmatrix.dev/docs/pipeline) ·
[DMX reference](https://devmatrix.dev/docs/dmx-reference) ·
[Builds](https://devmatrix.dev/builds) ·
[Pricing](https://devmatrix.dev/pricing) ·
[Request beta access](https://devmatrix.dev/request-beta)

</div>

---

## What is DevMatrix

[DevMatrix](https://devmatrix.dev) is a compiler for complete systems. You
describe the system in DMX, its specification language, and DevMatrix
deterministically compiles it into production code, tests, migrations,
infrastructure and evidence. Same spec in, same artifacts out, every run.

- **Bring your own model for authoring.** Claude, Codex, Cursor or your own
  model helps you write the spec. Compilation itself calls no model.
- **Production output.** Services, database schema and migrations, access
  policies, contract and security tests, and the infrastructure to run them.
- **Evidence with every build.** A software bill of materials and a signed
  certificate that lets anyone replay the build and check the result.
- **You own the code.**

## What this connector does

It connects **your own Claude Code** to DevMatrix through its **MCP server**,
so Claude Code can read and write your platform specs and wikis, validate
specs against the live compiler and, where you allow it, start compilations
and publish their attestations. The model runs in *your* client, never in
DevMatrix.

You sign in with **OAuth**, in your browser. There is no key to create, copy or
store: the first time Claude Code connects, the gateway answers with a `401`
challenge that names its authorization server, and Claude Code opens the
DevMatrix sign-in page. Claude Code keeps the access token itself.

```
Your Claude Code ──(MCP over HTTPS, OAuth access token)──▶ mcp.devmatrix.dev
                                                                │  forwards the token
                                                                ▼
                                                DevMatrix backend (validates +
                                                re-enforces tenant+platform scope)
```

> The gateway admits OAuth access tokens **only**. A Workshop API key
> (`dm_live_…`) is refused by kind (`401 OAUTH_REQUIRED`), and a static
> `Authorization` header in your MCP configuration switches Claude Code's OAuth
> sign-in off — so a registration that carries one can never connect. Earlier
> versions of this connector did exactly that; see *Upgrading* below.

## 1. Connect Claude Code

### Recommended — install as a plugin

```bash
/plugin marketplace add devmatrix-ai/devmatrix-mcp
/plugin install devmatrix@devmatrix
```

Then run `/mcp` in Claude Code, choose **DevMatrix → Authenticate**, and sign in
in the browser window that opens.

To update later: `/plugin marketplace update devmatrix` · to remove:
`/plugin uninstall devmatrix@devmatrix`.

### Alternative — register it yourself

```bash
./install.sh
```

`install.sh` takes no URL: it registers the DevMatrix gateway, so a typo or a
pasted link cannot send your sign-in to a host that is not DevMatrix. It
registers the server at user scope with `claude mcp add --transport http`,
replacing any earlier `DevMatrix` entry.

**Or by hand** — the same registration, one command:

```bash
claude mcp add --transport http --scope user DevMatrix https://mcp.devmatrix.dev/mcp
```

**Or per project** via `.mcp.json` (see [`.mcp.json.example`](./.mcp.json.example)):
copy it into your project root. It holds a URL and nothing else, so it is safe
to commit. Do **not** add a `headers` or `headersHelper` entry to it.

Verify:

```bash
claude mcp list        # DevMatrix should be listed (script/manual/.mcp.json)
/plugin                # the plugin shows under installed plugins
```

### Upgrading from a key-based version (1.1.0 and earlier)

Those versions sent a Workshop key as an `Authorization` header, which the
gateway now refuses. Updating the plugin, or re-running `./install.sh`, replaces
the registration. Files the old helper used are **not** deleted for you:
`~/.config/devmatrix/mcp-headers`, `~/.config/devmatrix/destination` and
`~/.config/devmatrix/*.env`. Nothing reads them any more — delete them, and
revoke in the Workshop any key you created only for MCP.

## 2. Use it

**Start from the product, not the spec.** Ask Claude Code to run the
`plan_application` prompt (in `/` commands it appears as
`/mcp__DevMatrix__plan_application`). It works with you phase by phase:

1. **Product and features**: who it serves, what it must do, what the first
   release includes, and compliance where it applies. Saved to the platform
   wiki as `product.md`, `functional.md` and, when needed, `compliance.md`.
2. **Architecture**: services, data, flows, security and infrastructure,
   saved as `architecture.md` once you confirm it.
3. **Specs from the wiki**: DMX specs written from the confirmed documents,
   each block citing the wiki section it comes from.
4. **Validate, compile, read the result and provenance, and publish**, with
   the publication shown to you before anything is published.

This is guidance: no tool refuses to work without the wiki.


Once connected, ask Claude Code things like:

- *"List my DevMatrix platforms and their specs."*
- *"Show me the `.dmx` source of the identity service spec."*
- *"Validate this spec before I save it."* → `validate_spec` (deterministic,
  compiler grammar — no guessing)
- *"Save this updated spec."* → versioned, exactly like saving in the Workshop
- *"Read the platform wiki for auth, then add a new `runbook.md`."*

### Tools

**Learning DMX**

| Tool | What it does |
|---|---|
| `dmx_authoring_guide` | The authoring workflow, its rules and the validate → fix → save loop. Start here. |
| `dmx_quickstart` | From zero to a first spec in one answer, with worked examples the compiler checks |
| `dmx_language_reference` | The DMX Language Reference, served live from the compiler, by section or search |
| `dmx_grammar` | The exact grammar the compiler parses with (platform, service or full) |

**Applications and platforms**

| Tool | What it does |
|---|---|
| `list_platforms` | The platforms this connection can reach |
| `create_application` | Create an application to author from zero, as the Workshop's *New application* does |

**Specs**

| Tool | What it does |
|---|---|
| `list_specs` | The specs of a platform: the platform spec first, then its services |
| `get_spec` | A spec's native **`.dmx`** source |
| `list_spec_versions` | The immutable version history of a spec |
| `restore_spec_version` | Restore one version as a new current version |

**Validating and saving**

| Tool | What it does |
|---|---|
| `validate_spec` | Validate `.dmx` against the live compiler, as a job, so a large spec gets its full report |
| `get_validation` | Read a validation job started by `validate_spec` |
| `save_spec` | Save and version a spec; the backend validates it and records a new immutable version |
| `save_spec_patch` | Save a spec by edits instead of re-sending it, for a few lines of a large spec |
| `save_spec_begin` | Begin saving a spec too large for one `save_spec` call |
| `save_spec_part` | Send one piece of that spec, checked against its digest |
| `save_spec_commit` | Assemble the pieces and save them as one `save_spec` would |
| `save_spec_abort` | Discard an upload and every piece sent to it; nothing is written |
| `mark_compilable` | Mark a validated spec ready to compile, after the backend re-checks it; it does not compile |

**Compilations**

| Tool | What it does |
|---|---|
| `start_compilation` | Start a compilation of a compilable spec, as the Workshop's Compile button does — only where you allowed it (below) |
| `get_compilation_status` | Where a compilation is, and whether it has ended |
| `get_compilation_result` | What became of a compilation: status, grade and score, checks passed and failed, tests by level, and your spec's warnings |
| `get_compilation_provenance` | The compilation's provenance you can read: its status and its evidence chain. The signature is shown in the publication preview |

**Publishing an attestation**

| Tool | What it does |
|---|---|
| `preview_publication` | Exactly what publishing a compilation's attestation to the public evidence repository would write, without writing it |
| `publish_attestation` | Publish that previewed attestation, by its digest; it is public and permanent |

**Platform wiki**

| Tool | What it does |
|---|---|
| `list_wiki` | A platform's wiki **`.md`** documents |
| `get_wiki` | A wiki document's original **`.md`** content |
| `upload_wiki` | Upload or replace wiki `.md` documents (versioned and reindexed) |

### Compiling and publishing

**Starting a compilation is off by default.** You turn it on per connection,
in the Workshop under **Settings → MCP Connections → "Allow this connection to
start compilations"**. Without it, `start_compilation` is refused by name and
nothing starts. A compilation started here runs with the same checks as the
Compile button, with its tests, in the mode the spec declares, and counts
against your organization's compile quota. Every start, and every refused
attempt, is recorded with the client and the model that asked.

**Publishing an attestation shows you first.** `preview_publication` returns
exactly what would be written to the public evidence repository — the path, the
name and the signed document — and `publish_attestation` publishes only that
preview, identified by its digest, after you say yes. If anything changed since
the preview, it is refused before anything leaves. A published attestation
cannot be withdrawn.

## Security

- **No stored secret.** Nothing in this repository, in your MCP configuration or
  in your projects holds a credential. Claude Code obtains the OAuth access
  token through your browser sign-in and keeps it itself; it travels only as an
  `Authorization` header over HTTPS.
- **OAuth only, by kind.** The gateway refuses anything that is not an OAuth
  access token before any backend round trip, so a leaked Workshop key cannot
  reach it.
- **Backend is the single authority.** The gateway holds no business logic; the
  backend validates the token and re-enforces the (tenant + platform) scope on
  **every** call.
- **Sign out** by running `/mcp` → DevMatrix → clear authentication, or remove
  the server.

## Endpoint

`https://mcp.devmatrix.dev/mcp`

## Troubleshooting

- **`claude: command not found`** — install Claude Code first
  (https://claude.com/claude-code), then re-run.
- **401 `OAUTH_REQUIRED`** — the registration still sends a Workshop key.
  Remove the `headers` / `headersHelper` entry (or re-run `./install.sh`), then
  authenticate from `/mcp`.
- **401 right after connecting, no browser window** — run `/mcp`, choose
  DevMatrix and **Authenticate**.
- **404 / "not found" on a platform you expected** — your account cannot reach
  that platform. Ask an owner of its organization for access.
- **Remove the connection:** `claude mcp remove DevMatrix`.

## License

Proprietary. See [LICENSE](./LICENSE).

## Trademarks

Claude and Claude Code are trademarks of Anthropic, PBC. Other product names
mentioned here are trademarks of their respective owners. They are named only
to say what this connector works with; DevMatrix is not affiliated with or
endorsed by any of them.

---

The MCP **server** (gateway) is operated by DevMatrix as part of its
infrastructure; this repository is the **client-side connector** only.

<div align="center">
<sub>© 2026 DevMatrix Inc. All rights reserved.</sub>
</div>
