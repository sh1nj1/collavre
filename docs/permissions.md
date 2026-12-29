# Permission System

## Permission Levels

Five levels, hierarchical (ascending order):
- `:no_access` - Explicitly blocked
- `:read` - View Creative content without chat messages
- `:feedback` - View and leave comments
- `:write` - Edit content (includes feedback)
- `:admin` - Manage permissions (includes write)

## Permission Model

Permissions are stored as `CreativeShare` records:

```ruby
class CreativeShare < ApplicationRecord
  belongs_to :user, optional: true  # nil = public share
  belongs_to :creative

  enum :permission, { no_access: 0, read: 1, feedback: 2, write: 3, admin: 4 }
end
```

## Inheritance

A link uses its origin for content permissions. Each tree inherits shares from its ancestors.

```ruby
# For nested creatives
creative.effective_origin  # Self unless linked

# Permission check considers inheritance
creative.has_permission?(user, :read)   # => true/false
creative.has_permission?(user, :write)
creative.has_permission?(user, :admin)
```

## Controller Authorization

```ruby
class CreativesController < ApplicationController
  before_action :set_creative
  before_action :ensure_read_permission
  before_action :ensure_write_permission, only: [:edit, :update]
  before_action :ensure_admin_permission, only: [:destroy]

  private

  def ensure_read_permission
    return if @creative.has_permission?(Current.user, :read)
    render_forbidden
  end

  def ensure_write_permission
    return if @creative.has_permission?(Current.user, :write)
    render_forbidden
  end

  def ensure_admin_permission
    return if @creative.has_permission?(Current.user, :admin)
    render_forbidden
  end
end
```

## Link Removal

`Creative#destroyable_by?` permits the persisted owner of a linked shell
(`user_id`, not the origin-resolving `user` association) to remove that shell,
even without origin edit access. It retains the Kollavy access-scope gate and
the existing admin deletion rule for other cases. This grants no origin
permissions. The context menu labels linked-shell deletion as "Remove link";
the origin tree is preserved for either deletion option.

## Creating Permissions

```ruby
# Grant access
CreativeShare.create!(user: user, creative: root_creative, permission: :write)

# Via invitation
Invitation.create!(
  inviter: current_user,
  creative: creative,
  permission: :read
)
```

## Owner Permissions

The creative's owner (`user_id`) always has admin access. This is enforced in
`Collavre::Creatives::PermissionChecker`, which grants the owner full access
regardless of any `CreativeShare` record.

---

## Live permission resolution

The closure table includes each creative at generation zero. For a named
reader, the closest named share wins over any public grant, including when
the named share denies access. Without a named entry, use the nearest
public entry. Owners have admin rights on their own rows.

- `PermissionChecker` reads the current shares for one creative. Replay checks
  also reload the creative and bypass the Active Record query cache.
- `PermissionResolver` applies the same precedence to SQL scopes before limits.
  `PermissionFilter#readable_ids` requires both placement and origin access for
  links. The owner's children list preserves owned shells. Content operations
  still require access to the origin. `ranks_for` reports content ranks only.
- `ChildrenIndex` batches presence checks with EXISTS. Interactive expansion
  sends `X-Tree-Page: 1` for the first 50 visible children and follows
  `next_cursor` as the `cursor` query parameter. Calls without either option
  retain the complete list for existing consumers.
  Progress searches also leave collapsed branches unread. Their `load_url`
  carries the filters and `filter_root_id`, the page whose scope the search
  covers (empty for a global search). The reader needs read access to that page.
- Share writes reconcile topic pointers and expire public CDN assets on
  revocation. Moving a public subtree also expires public assets.

Before migrating, stop old writers and drain the old authz queue. The
migration drops derived rows and leaves grants intact. Restart all
processes on the new revision together. Rolling back requires rebuilding
the old derived table before starting older workers.

## Kollavy conversation isolation

Queued and approval-resumed Kollavy turns require current `feedback` permission
before prompt construction, reply creation, and provider handoff. These checks
read authoritative shares so a downgrade to `read` cancels the turn immediately.

Kollavy is shared with every human Inbox, but those grants must never combine
into one searchable workspace. During a Kollavy turn, `Kollavy::AccessScope`
intersects ordinary creative permissions with the server-side task's creative
and its descendants. A missing or mismatched task context allows no creative
data. This is a restriction, not user impersonation or an additional grant.

The boundary applies to search, direct reads, recursive tree output, topic and
attachment tools, schedules, and creative mutations. Linked creatives must have
both their placement and resolved origin inside the tree. The server-owned task
shell is admitted when a turn starts on a link outside its origin hierarchy;
its origin chain must still stay within that hierarchy. Other external shells
and placement ancestors remain excluded. Prompt references
and configured context creatives follow the same boundary. Parentless creation
is rejected; users should open another creative's chat to work in that tree.
Source-code tools remain available independently of creative data.

`ai_agent_create` is assigned to Kollavy by default. Editors can grant or
revoke it in an agent's tool settings. Execution checks the persisted grant
and requires a task belonging to the calling agent. Only the creative's human
owner can approve the call, regardless of the agent's `agent_conf`: the tool
declares `creative_owner_approval?`, so the approval request goes to that owner
even on a screening-flagged turn (which otherwise asks the agent's owner), and
execution refuses an approval decided by anyone else. The server
derives ownership from the task's creative. The agent goes through
`AgentRegistration`, the same path as the "Add AI agent" form: no tools, the
owner's default LLM, and a `feedback` share on the conversation's creative.

Rollback-only review draft capture retains the original agent turn for scoped
authorization while suspending normal turn history. Capture does not widen
permissions, and its temporary authorization context is restored on failure.

### Approved agent tool execution

Approved invocations recheck the task creative's current read grant before
dispatch. During execution, `Current.authoritative_permissions` routes each
`PermissionChecker` check through current shares, including the tool's write
target and move destination. This context follows nested meta-tool calls and
is restored on success or failure. Approval never preserves a revoked grant
or borrows the approver's permissions.

### Agent tool execution allowlist

An AI agent's persisted `tools` selection authorizes execution, in addition to
choosing provider tool schemas. An empty selection grants no tools. Execution
checks read the current database value without the request query cache so a
queued call or approval cannot retain a revoked grant.

The guard applies to RubyLLM calls, direct MCP calls, and targets dispatched by
`meta_tool` (including nested `run`/`call` aliases and approval replay). Selecting
`meta_tool` grants no implicit permission to its targets. CLI workspace callback
tokens use the workspace agent's allowlist even when the token belongs to a
human. Ordinary human MCP access remains governed by existing permissions.
A Codex CLI `approval_request` with `task_id` acts on behalf of the task's
agent, so it also requires that agent to have `approval_request` selected, even
when called with the creator's own token. The task-id hint is only added to a
CLI turn's prompt when the agent has that grant.
Creative permissions and tool approval requirements still apply independently.
This controls Collavre tool execution, not a remote CLI's native shell tools.

MCP `tools/list` and `meta_tool` discovery (`list`, `list_summary`, `search`,
and `get`) expose only tools in the current agent's persisted allowlist,
intersected with the existing tool/creative access restrictions. A meta-only
grant exposes only `meta_tool`; it does not expose its unselected targets.
Human configuration screens still offer tools the owner can grant.
