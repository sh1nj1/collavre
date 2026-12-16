# Pull requests across providers

Collavre follows pull requests in topics through one interface, so the same
tools work whether the repository is on GitHub or has no hosting service at
all. This page describes that interface and how to add a provider.

## Tools

All of them live in the core engine (`engines/collavre/app/services/collavre/tools/pr_*_service.rb`)
and take the topic the caller is working in. The provider is chosen from the
pull request URL, or from the repository name when opening one.

| Tool | What it does | GitHub | Local |
|------|--------------|--------|-------|
| `pr_create` | Open a pull request and follow it in the topic | Use `collavre gh pr create`, then `pr_monitor` | Yes |
| `pr_details` | Title, body, author, state, branches | Yes | Yes |
| `pr_diff` | Diff, truncated to `max_length` | Yes | Yes |
| `pr_commits` | Commit messages | Yes | Yes |
| `pr_monitor` | Follow a pull request in a topic | Yes | Yes |
| `pr_state_set` | Correct, close or reopen | Correction only | Yes |
| `pr_merge` | Record a squash merge | Use `collavre gh pr merge --squash` | Yes |

An operation a provider does not support returns `{ ok: false, error: ... }`
naming what to use instead. `github_pr_details`, `github_pr_diff` and
`github_pr_commits` remain for existing callers and are deprecated.

Opening and merging on GitHub stay with the `collavre gh` wrapper on purpose:
`CollavreGithub::CredentialGrant` decides there whose GitHub account an agent
may act as, and the server-side tools do not bypass that decision.

## Pieces

- `Collavre::ChangeRequests::Provider` — the interface. A provider overrides
  `key`, `ref_for(url)`, `handles_repository?(topic, repository)` and whichever
  of `create`, `details`, `diff`, `commits`, `merge`, `monitor`, `set_state` it
  supports. The rest raise `Provider::Unsupported`.
- `Collavre::ChangeRequests::Registry` — the registered providers. The local
  provider is always present and asked last.
- `Collavre::ChangeRequestChannel` — the topic chip shared by every provider:
  the open / merged / closed badge and the attached, closed and reopened
  messages. `CollavreGithub::GithubPrChannel` and `Collavre::LocalPrChannel`
  inherit it.
- `Collavre::ChangeRequests::ChannelStateUpdater` — moves a chip to a new
  state, posts the matching message and detaches or reactivates it.

## Local pull requests

For a repository with no hosting service, `pr_create` stores a
`Collavre::ChangeRequest` (table `change_requests`) on the topic's creative and
attaches a chip that links to `/change_requests/:id`, where people read the
description, commits and diff. Review happens in the topic.

The repository is on the machine where the agent runs, which the server
usually cannot reach. So the diff and commit messages are a snapshot the caller
passes to `pr_create`; calling it again for the same repository and head branch
refreshes the open pull request instead of opening another. For the same
reason the squash merge is done in the repository by the caller, and `pr_merge`
records it. Anyone who can read the creative can read its pull requests.

## Adding a provider

Create an engine (see [engine_development.md](engine_development.md)) that
depends on `collavre`, subclass `Collavre::ChangeRequests::Provider` and
`Collavre::ChangeRequestChannel`, and register the provider:

```ruby
initializer "collavre_gitea.register_change_request_provider", after: :load_config_initializers do
  Rails.application.config.to_prepare do
    Collavre::ChangeRequests::Registry.register(CollavreGitea::ChangeRequestProvider.new)
  end
end
```

The core engine never references a provider engine; see
`CollavreGithub::ChangeRequestProvider` for a complete example.
