# How to configure MCP remote servers

## Create OAuth Application and PAT

Profile > OAuth Applications > New Application
Create Personal Access Token after creating oauth application

## Google Antigravity

```json
{
    "mcpServers": {
        "collavre-mcp-server": {
            "command": "npx",
            "args": [
                "mcp-remote",
                "http://localhost:3000/mcp/sse",
                "--header",
                "Authorization: Bearer ${AUTH_TOKEN}"
            ],
            "env": {
                "AUTH_TOKEN": "..."
            }
        }
    }
}
```

## Sessions

Each connection to `/mcp/sse` is its own session. The first event on the stream,
`endpoint`, carries the URL for that session's messages:

```
event: endpoint
data: /mcp/messages?session_id=...
```

Clients must post to that exact URL. MCP client libraries do this on their own.
Responses are written only to the stream of the session that sent the request.

| Response | Meaning |
|----------|---------|
| `400` | The URL has no `session_id`. |
| `404` | The session is closed, unknown, or belongs to another user or agent. Reconnect to `/mcp/sse`. |

Sessions are held in the memory of the web process. Running more than one web
process or host requires routing a client's stream and messages to the same one.
