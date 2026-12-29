# Collavre Engines

A per-engine reference of the models, controllers, services, and routes that
make up each engine. For the host-shell loading mechanism and engine
responsibilities at a glance, see [host_architecture.md](host_architecture.md);
for how to build a new engine, see [engine_development.md](engine_development.md).

## Core Engine (`engines/collavre/`)

The main application engine containing:

### Models
- `Collavre::User` - Authentication, profile
- `Collavre::Creative` - Hierarchical content (closure_tree)
- `Collavre::CreativeShare` - Access control (permission per creative per user)
- `Collavre::Comment` - Threaded comments
- `Collavre::CommentAction` - Execution and recovery state of a comment's action ([comment_actions.md](comment_actions.md))
- `Collavre::CommentAuthorship` - Who or what wrote a message stored under another name (delegated, automatic, scheduled)
- `Collavre::Invitation` - Sharing invites
- `Collavre::Topic` - Comment grouping
- `Collavre::Tag` - Creative tags
- `Collavre::Label` - Creative labels
- `Collavre::Task` - Tasks linked to creatives
- `Collavre::ActivityLog` - Audit log entries
- `Collavre::CalendarEvent` - Calendar integrations
- `Collavre::Session` - User sessions
- `Collavre::Device` - Push notification devices

### Controllers
- `Collavre::SessionsController` - Login/logout
- `Collavre::UsersController` - User management
- `Collavre::CreativesController` - CRUD + tree operations
- `Collavre::Creatives::PptPreviewsController` - Shared editor and Creative `.pptx`, `.md`, `.html`, and `.pdf` attachment previews using the slide layout; saved files require read permission on an attachment-owning origin, and unattached uploads require uploader access.
- `Collavre::SeoController` - `/sitemap.xml` and dynamic `/robots.txt`; sitemap lists active, unlinked creatives at any depth with an explicit public read grant and anonymous read access. Responses advertise a one-hour public cache lifetime; more than 10,000 entries produce a sitemap index with `?page=` links. When `creatives_login_required` is enabled, the sitemap is empty and robots disallows all crawling.
- `Collavre::CommentsController` - Comment management
- `Collavre::TasksController` - Task management
- `Collavre::TopicsController` - Topic management
- `Collavre::CalendarEventsController` - Calendar events
- `Collavre::ContactsController` - Contacts

### Key Services
- `Collavre::Creatives::TreeBuilder` - Builds creative tree structure
- `Collavre::MarkdownConverter` - Convert markdown content
- `Collavre::MarkdownImporter` - Import from markdown
- `Collavre::PptRenderer` - Render PowerPoint slides to HTML without creating creatives; shared by attachment previews and `PptImporter`.
- `Collavre::PptPreview` - Cache rendered attachment slides by blob key and locale for seven days.
- `Collavre::Creatives::FilterPipeline` - Filtering creatives
- `Collavre::AiAgentService` - AI agent coordination
- `Collavre::McpService` - MCP tool management
- `Collavre::ChangeRequests::Registry` - Pull request providers behind the `pr_*` tools; `Collavre::ChangeRequest` records pull requests for repositories without a hosting service (see [change_requests.md](change_requests.md))

---

## OpenClaw Engine (`engines/collavre_openclaw/`)

AI agent integration via OpenClaw Gateway.

### Models
- `CollavreOpenclaw::PendingCallback` - Async request tracking
- `CollavreOpenclaw::ProcessedAiRun` - Idempotency ledger for processed AI runs

### Key Classes
- `CollavreOpenclaw::OpenclawAdapter` - API client
- `CollavreOpenclaw::AiClientExtension` - Rails AI integration
- `CollavreOpenclaw::CallbackProcessorJob` - Handle async responses
- `CollavreOpenclaw::WebsocketClient` - WebSocket connection to OpenClaw Gateway
- `CollavreOpenclaw::ConnectionManager` - Manages WebSocket lifecycle

### Routes
```
/openclaw/callback/:user_id    # Async callback receiver
/openclaw/health              # Gateway health check
```

---


## GitHub Engine (`engines/collavre_github/`)

Connect GitHub repositories and receive webhook events.

### Models
- `CollavreGithub::Account` - OAuth tokens and GitHub credentials
- `CollavreGithub::RepositoryLink` - Creative ↔ GitHub repository mapping
- `CollavreGithub::RepositoryMembership` - Personal opt-in for a repository link and its descendants
- `CollavreGithub::GithubPrChannel` - PR discussion channel attached to a topic
- `CollavreGithub::WebhookDelivery` - Webhook delivery idempotency ledger

### Key Classes
- `CollavreGithub::Client` - GitHub API wrapper
- `CollavreGithub::WebhookProvisioner` - Manage repository webhooks
- `CollavreGithub::Tools::GithubPrDetailsService` - Fetch PR details
- `CollavreGithub::Tools::GithubPrDiffService` - Fetch PR diffs
- `CollavreGithub::Tools::GithubPrCommitsService` - Fetch PR commits
- `CollavreGithub::Tools::PrMonitorService` - GitHub half of `pr_monitor`
- `CollavreGithub::Tools::PrStateSetService` - GitHub half of `pr_state_set`
- `CollavreGithub::ChangeRequestProvider` - GitHub behind the common `pr_*` tools (see [change_requests.md](change_requests.md))

### Personal membership

Admins manage links and hooks. Readers can join or leave a verified link from
the Creative overflow menu. Membership applies to the entire link subtree,
even when joined from a child. Link owners also opt in explicitly.
Joining and author verification both check the repository ID using the member's token.

Webhooks and polling route new PR comments and reviews through the monitored
topic's normal routing policy. Jev may select no responder. Verified members
with feedback permission on the target Creative speak under their own names.
Other authors, including external bots, appear as Channel. Edited comments
and sender mismatches remain visible without triggering dispatch. GitHub
credential access and routing for CI failures and merges are unchanged.

### Routes
```
/github/...                  # GitHub integration UI
/github/webhooks             # Webhook receiver
/github/api/token            # API token exchange
/auth/github/callback        # OAuth callback
```

---

## Slack Engine (`engines/collavre_slack/`)

Sync comments with Slack channels.

### Models
- `CollavreSlack::SlackAccount` - OAuth tokens per workspace
- `CollavreSlack::SlackChannelLink` - Creative ↔ Slack channel mapping
- `CollavreSlack::SlackCommentLink` - Comment ↔ Slack message mapping
- `CollavreSlack::SlackInboundReservation` - Inbound event deduplication
- `CollavreSlack::SlackMessageLog` - Sent message audit log
- `CollavreSlack::SlackUserMapping` - Collavre user ↔ Slack user mapping

### Key Classes
- `CollavreSlack::SlackClient` - Slack API wrapper
- `CollavreSlack::SlackEventHandler` - Process inbound Slack events
- `CollavreSlack::SlackMessageDispatcher` - Send messages to Slack
- `CollavreSlack::SlackIntegrationService` - High-level operations

### Routes
```
/slack/...    # Slack integration UI and webhooks
```

---

## Completion API Engine (`engines/collavre_completion_api/`)

OpenAI-compatible chat completion API.

### Routes
```
/api/v1/chat/completions    # Chat completion endpoint
/api/v1/models              # Available models list
```

---

## Plan Engine (`engines/collavre_plan/`)

Plans timeline and tagging for creatives.

### Models
- `Collavre::Plan` - Plan record (tagged to creatives)

### Key Classes
- `Collavre::Creatives::PlanTagger` - Tag creatives with a plan

### Routes
```
/plans                       # Plans index
/creative_plan               # Plan association for a creative
```

---

## Translation Engine (`engines/collavre_translation/`)

Translates creative titles, bodies, and comments into English or Korean for
eligible readers. It owns the translation cache, reader preference, and
background jobs on the `translations` queue. Edits, exports, and agent context
continue to use the source text. See the [translation engine guide](../engines/collavre_translation/README.md)
for model configuration, reader permissions, and worker setup.

## Embedding Engine (`engines/collavre_embedding/`)

Adds search by meaning to the core search. It registers a semantic provider with
`Collavre::Search::SemanticProvider` and owns the model calls and the vector
table. Core keeps the text index, keyword search, access filters and ranking, and
works without this engine. See the [embedding engine guide](../engines/collavre_embedding/README.md)
for setup.
