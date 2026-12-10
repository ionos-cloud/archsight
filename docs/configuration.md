# Configuration

Archsight reads the settings of the person (or the deployment) running it, such as access tokens and the URLs of other systems,
from one file with a section per integration. What the resources describe, the architecture itself, does not belong here: it is
defined in the [resources directory](/doc/tool) you point Archsight to.

## The configuration file

The default location is `~/.config/archsight/archsight.yaml`. Set `ARCHSIGHT_CONFIG` to use another file.

```yaml
confluence:
  token: <personal access token>
  drawio: true
jira:
  issue_url: https://jira.example.com/browse/{issue}
github:
  token_command: gh auth token --hostname github.com
gitlab:
  token: <personal access token>
```

The file is optional: a setting that is not in it is taken from the environment, and features that need a setting you have not
given (for example the Jira links) are simply off. Unknown sections and keys are ignored. Keep the file private, it holds tokens
(`chmod 600 ~/.config/archsight/archsight.yaml`). Archsight never prints a token and never writes one to a log or an error
message; an error about the file names the file only.

## Environment variables

Every setting can also be given as an environment variable named `ARCHSIGHT_<SECTION>_<KEY>`. The variable replaces the value in
the file, and with all settings in the environment there is no need for a file at all, which suits containers and CI. A variable
that is set but empty counts as not set.

## Settings

| Setting in the file | Environment variable | Used for |
|---------------------|----------------------|----------|
| `confluence.token` | `ARCHSIGHT_CONFLUENCE_TOKEN` (also `CONFLUENCE_TOKEN`) | Personal access token of the Confluence that `archsight export --to confluence` writes to, see [Exporting to Confluence](/doc/pages#exporting-to-confluence) |
| `confluence.drawio` | `ARCHSIGHT_CONFLUENCE_DRAWIO` (also `CONFLUENCE_DRAWIO`) | `true` if that Confluence has the draw.io app: diagrams are then exported as draw.io macros instead of images. Default `false` (`--drawio` / `--no-drawio` decide per run) |
| `jira.issue_url` | `ARCHSIGHT_JIRA_ISSUE_URL` | Where the issues live, with `{issue}` in place of the key: `{jira:PROJ-123}` in a page becomes a link, see [Macros](/doc/pages#macros). Only `http(s)` URLs are used |
| `jira.server` | `ARCHSIGHT_JIRA_SERVER` | Name of the Jira server as Confluence knows it (the `server` parameter of its Jira macro). Needed by the Confluence export when Confluence has more than one Jira server: without it the exported `{jira:KEY}` macros have no server and Confluence shows an error |
| `jira.server_id` | `ARCHSIGHT_JIRA_SERVER_ID` | Id of that server (the `serverId` parameter). Copy both from the storage format of a Jira macro that already works in Confluence (page "Edit in storage format") |
| `jira.token` | `ARCHSIGHT_JIRA_TOKEN` (also `JIRA_TOKEN`) | Token of the Jira imports (`Jira`, `JiraMetrics`) |
| `github.token` | `ARCHSIGHT_GITHUB_TOKEN` (also `GITHUB_TOKEN`) | Token of the GitHub import |
| `gitlab.token` | `ARCHSIGHT_GITLAB_TOKEN` (also `GITLAB_TOKEN`) | Token of the GitLab import |
| `gitlab.host` | `ARCHSIGHT_GITLAB_HOST` | GitLab host used by a GitLab import that has no `import/config/host` |
| `gitlab.fingerprint` | `ARCHSIGHT_GITLAB_FINGERPRINT` | SHA256 fingerprint (colon-separated hex) the GitLab certificate is pinned to, for self-signed or internal CAs; used when the import has no `import/config/sslFingerprint`, and only for the host in `gitlab.host` (any host if that is unset) |
| `gitea.token` | `ARCHSIGHT_GITEA_TOKEN` (also `GITEA_TOKEN`) | Token of the Gitea import |
| `<github\|gitlab\|gitea\|jira>.token_command` | `ARCHSIGHT_<SECTION>_TOKEN_COMMAND` | A command that prints the token, used when no token is set, e.g. `gh auth token --hostname github.com` or `glab auth token`. Split like a shell line but run without a shell, once per run; its output is never logged |
| `pdf.typst` | `ARCHSIGHT_PDF_TYPST` | Path of the `typst` command that typesets the [PDF export](/doc/pdf-export), if it is not on the `PATH` |
| `pdf.dot` | `ARCHSIGHT_PDF_DOT` | Path of Graphviz' `dot` command that draws the dependency graph in the [PDF export](/doc/pdf-export), if it is not on the `PATH`. Without it the PDF of a resource has no graph |
| `pdf.timeout` | `ARCHSIGHT_PDF_TIMEOUT` | Seconds a PDF may take to typeset before it is cancelled. Default `60` |
| `pdf.remote_images` | `ARCHSIGHT_PDF_REMOTE_IMAGES` | `false` stops the PDF export from fetching images that a page embeds by URL (default: fetched, public hosts only) |
| `pdf.max_analyses` | `ARCHSIGHT_PDF_MAX_ANALYSES` | How many `![[Analysis/...]]` embeds one PDF may run (each can take as long as its own timeout). Default `5`; further ones are shown as a note |
| `slides.script_hosts` | `ARCHSIGHT_SLIDES_SCRIPT_HOSTS` | `https://` hosts (space or comma separated) from which an HTML [slide deck](/doc/slide-decks) may load scripts, styles and fonts. Default `https://unpkg.com https://cdn.jsdelivr.net https://cdnjs.cloudflare.com` |
| `import.cache_root` | `ARCHSIGHT_IMPORT_CACHE_ROOT` | Where the GitHub, GitLab, Gitea and repository imports clone repositories, and what importers of the resources repository get as `cache_root` / `ARCHSIGHT_CACHE_DIR`. Default `~/.cache/archsight/git`; an import's own `import/config/cacheRoot` wins, see [Importers of the Resources Repository](/doc/import#importers-of-the-resources-repository). Every import makes sure the clones are not indexed by Spotlight (macOS): an empty `.metadata_never_index` in `~/.cache/archsight`, or in the cache root when it is elsewhere |

## Command line

`archsight export --config PATH` reads that file for one run. The CLI options `--drawio` and `--no-drawio` override
`confluence.drawio`.

## Containers

In [Docker](/doc/docker) either pass the settings as variables, which is the simplest way,

```bash
docker run -e ARCHSIGHT_JIRA_ISSUE_URL='https://jira.example.com/browse/{issue}' \
  -p 4567:4567 -v "/path/to/resources:/resources" ghcr.io/ionos-cloud/archsight
```

or mount the file and point `ARCHSIGHT_CONFIG` at it (`-v "$HOME/.config/archsight/archsight.yaml:/config/archsight.yaml:ro" -e
ARCHSIGHT_CONFIG=/config/archsight.yaml`). On [Kubernetes](/doc/kubernetes) put tokens in a Secret and expose them as environment
variables, plain values such as the Jira URL can go into the pod's environment directly.
