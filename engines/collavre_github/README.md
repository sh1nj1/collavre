# Collavre GitHub

GitHub integration engine for Collavre.

## Documentation

**→ [Full Setup Guide](docs/SETUP.md)** — OAuth, webhooks, workflow rules, on-premises deployment

## Features

- OAuth authentication with GitHub (including GitHub Enterprise)
- Repository linking to Creatives
- Webhook → System Comment automatic creation
- **MCP Tools** for AI Agents to analyze PRs
- Optional workflow rules for merged PRs

## Architecture

```
GitHub Webhook (pull_request event)
     │
     ▼
System Comment created in linked Creative
     │
     ▼
github_pr_merged event on merge
     │
     ▼
Matching workflow rule (if configured) → Selected agent or Auto
```

## Quick Start

1. Register a GitHub OAuth App ([details](docs/SETUP.md#1-register-a-github-oauth-application))
2. Set `GITHUB_CLIENT_ID` and `GITHUB_CLIENT_SECRET`
3. Link a repository to a Creative via the integration modal
4. Optionally [configure documentation sync after merge](docs/SETUP.md#5-sync-documentation-after-merge)

## Installation

```ruby
# Gemfile
gem "collavre_github", path: "engines/collavre_github"
```

## License

AGPL
