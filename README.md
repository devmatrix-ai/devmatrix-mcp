# DevMatrix MCP — Workshop connector for Claude Code

> ⚠️ **Temporary:** this connector currently points to the **dev** gateway
> (`mcp-dev.devmatrix.dev`) — use a Workshop key from `dev.devmatrix.dev`. The
> prod gateway (`mcp.devmatrix.dev`) does not yet have the Workshop-key backend;
> it will switch to prod once released.

Drive the **DevMatrix Workshop** (read & write specs and platform wikis) from
**your own Claude Code** — your Claude subscription, used interactively, 100%
within Anthropic's Terms of Service. DevMatrix exposes the Workshop as an
**MCP server**; the LLM runs in *your* client, never in DevMatrix.

You authenticate with a **Workshop API key** (`dm_live_…`) that you create in
the Workshop UI. The key is **platform-scoped and Workshop-only** by design:
it can only touch the platform(s) you grant it, and only Workshop features —
nothing else (no billing, no members, no compiles).

```
Your Claude Code ──(MCP over HTTPS, Bearer dm_live_…)──▶ mcp.devmatrix.dev
                                                              │  forwards the key
                                                              ▼
                                              DevMatrix backend (validates +
                                              re-enforces tenant+platform scope)
```

## 1. Get a Workshop key

In the DevMatrix Workshop: **Settings → API Keys → New Workshop key**.
- Pick the **platform(s)** the key may access (one or many).
- Choose **read** or **read + write**.
- Copy the key (`dm_live_…`) **once** — it is shown only at creation.

## 2. Connect Claude Code

### Recommended — install as a plugin

```bash
/plugin marketplace add devmatrix-ai/devmatrix-mcp
/plugin install devmatrix@devmatrix
```

Claude Code prompts for your Workshop key once and holds it in your credentials
store: the macOS Keychain where that is available, otherwise a file in your home
directory. Either way it stays out of `settings.json`, out of your projects and
out of any repository.

To update later: `/plugin marketplace update devmatrix` · to remove:
`/plugin uninstall devmatrix@devmatrix`.

### Alternative — register it yourself

**Nothing here ever takes your key as an argument.** An argument goes into your
shell history and, while the command runs, into `ps` for every other account on
the machine. So the registration carries a *variable reference* and the key
lives in one file, outside every project, readable only by you.

```bash
mkdir -p ~/.config/devmatrix
touch ~/.config/devmatrix/dev.env && chmod 600 ~/.config/devmatrix/dev.env
# put one line in it:  DEVMATRIX_WORKSHOP_KEY_DEV=dm_live_…

./install.sh dev            # local | dev | prod
set -a; . ~/.config/devmatrix/dev.env; set +a   # before starting Claude Code
```

`install.sh` takes a *destination*, not a URL: each destination has one gateway
and one key variable, so a key issued for QA cannot be sent to production.

**Or manually** (Claude Code's native HTTP MCP transport) — note the single
quotes, which are what keep the shell from expanding the reference:

```bash
claude mcp add --transport http DevMatrix https://mcp-dev.devmatrix.dev/mcp \
  --header 'Authorization: Bearer ${DEVMATRIX_WORKSHOP_KEY_DEV}'
```

**Or per-project** via `.mcp.json` (see [`.mcp.json.example`](./.mcp.json.example)):
copy it into your project root as-is. It names the variable, so the file is safe
to commit — **do not** replace the reference with the key itself.

Verify:

```bash
claude mcp list        # DevMatrix should be listed (manual/.mcp.json modes)
/plugin                # the plugin shows under installed plugins
```

## 3. Use it

Once connected, ask Claude Code things like:

- *"List my DevMatrix platforms and their specs."*
- *"Show me the `.dmx` source of the identity service spec."*
- *"Validate this spec before I save it."* → `validate_spec` (deterministic,
  compiler grammar — no guessing)
- *"Save this updated spec."* → versioned, exactly like saving in the Workshop
- *"Read the platform wiki for auth, then add a new `runbook.md`."*

### Tools

| Tool | What it does |
|---|---|
| `list_platforms` | Platforms this key is scoped to |
| `list_specs` | Specs (platform + services) of a platform |
| `get_spec` | A spec's native **`.dmx`** source |
| `list_wiki` | A platform's wiki **`.md`** documents |
| `get_wiki` | A wiki document's original **`.md`** content |
| `validate_spec` | Validate `.dmx` against the live compiler grammar |
| `save_spec` | Save + version a spec (immutable version history) |
| `upload_wiki` | Upload/replace a platform wiki `.md` (versioned + reindexed) |

> Compiling is **not** an MCP tool — by design, a Workshop key can never trigger
> a compile. Authoring stays in your hands; you compile from the Workshop UI.

## Security

- **Your key, your machine.** With the plugin it rests in your credentials store
  (macOS Keychain where available, otherwise a file in your home directory). With
  the manual modes it rests in one file outside your projects, at mode `600`, and
  what goes into Claude Code's config is a *reference to a variable*, not the key.
  Either way it travels only as an `Authorization` header over HTTPS — never
  placed in a browser, never exposed to page JS.
- **One key, one destination.** A key authorises the gateway that issued it and
  no other. Selecting a destination is not authorisation for it, and nothing here
  will carry a credential across: each destination reads its own variable
  (`DEVMATRIX_WORKSHOP_KEY_LOCAL` / `_DEV` / `_PROD`), and there is no argument
  that makes one destination read another's.
- **Ultra-scoped.** A leaked key reaches only its granted platform(s) and only
  Workshop read/(write) — never destructive or account-wide actions.
- **Backend is the single authority.** The gateway holds no business logic; the
  backend validates the key and re-enforces the (tenant + platform) scope on
  **every** call.
- **Rotate** keys from the Workshop UI; revoking is immediate.

## Endpoints

| Environment | MCP URL |
|---|---|
| Production | `https://mcp.devmatrix.dev/mcp` |
| Dev (QA) | `https://mcp-dev.devmatrix.dev/mcp` |
| Local stack | `http://localhost:8090/mcp` |

```bash
./install.sh dev     # local | dev | prod — the gateway is not an argument
```

Each destination has its own key file and its own variable:

| Destination | Key file | Variable |
|---|---|---|
| `local` | `~/.config/devmatrix/local.env` | `DEVMATRIX_WORKSHOP_KEY_LOCAL` |
| `dev` | `~/.config/devmatrix/dev.env` | `DEVMATRIX_WORKSHOP_KEY_DEV` |
| `prod` | `~/.config/devmatrix/prod.env` | `DEVMATRIX_WORKSHOP_KEY_PROD` |

## Troubleshooting

- **`claude: command not found`** — install Claude Code first
  (https://claude.com/claude-code), then re-run.
- **401 on first tool call** — the key is invalid, revoked, or expired. Create
  a fresh Workshop key.
- **404 / "not found" on a platform you expected** — that platform is not in
  the key's scope. Add it to the key's scope in the Workshop UI (or create a
  new key) and reconnect.
- **401 right after connecting** — the key variable is not in Claude Code's
  environment. Load the key file in the shell you start Claude Code from:
  `set -a; . ~/.config/devmatrix/<destination>.env; set +a`.
- **`install.sh` refuses with a `chmod 600` hint** — the key file is readable by
  other accounts on the machine. Run the command it prints and re-run.
- **Remove the connection:** `claude mcp remove DevMatrix`.

---

The MCP **server** (gateway) is operated by DevMatrix as part of its
infrastructure; this repository is the **client-side connector** only.
