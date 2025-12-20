import { useState } from 'react';
import { Copy, Check } from 'lucide-react';

const MCP_CONFIG_SNIPPET = `{
  "mcpServers": {
		"bugpoint": {
			"type": "sse",
			"url": "https://mcp.bugpoint.danielkumlin.com/sse",
			"headers": {
				"X-BugPoint-LLM-API-Key": "<your-llm-key>"
			}
		}
  }
}`;

export function SetupScreen() {
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(MCP_CONFIG_SNIPPET);
      setCopied(true);
      setTimeout(() => setCopied(false), 2000);
    } catch (err) {
      console.error('Failed to copy:', err);
    }
  };

  return (
    <div className="min-h-screen bg-background text-foreground flex items-center justify-center p-8">
      <div className="max-w-2xl w-full space-y-8">
        {/* Header */}
        <div className="text-center space-y-4">
          <h1 className="text-4xl font-bold tracking-tight">🔍 BugPoint</h1>
          <p className="text-lg text-muted-foreground max-w-xl mx-auto">
            A visual debugging assistant that analyzes your code, generates control flow diagrams, 
            and helps identify bugs through interactive test execution.
          </p>
        </div>

        {/* How to Use */}
        <div className="space-y-4">
          <h2 className="text-xl font-semibold">Getting Started</h2>
          
          <ol className="space-y-4 list-decimal list-inside">
            <li className="text-muted-foreground">
              <span className="text-foreground font-medium">Add MCP server config</span>
              <span className="text-muted-foreground"> — Add the configuration below to your IDE's MCP settings</span>
            </li>
            <li className="text-muted-foreground">
              <span className="text-foreground font-medium">Restart your IDE</span>
              <span className="text-muted-foreground"> — Ensure the MCP server connection is established</span>
            </li>
            <li className="text-muted-foreground">
              <span className="text-foreground font-medium">Ask the agent to call the BugPoint tool</span>
              <span className="text-muted-foreground"> — Describe a bug or error you want to investigate</span>
            </li>
            <li className="text-muted-foreground">
              <span className="text-foreground font-medium">Click the returned UI link</span>
              <span className="text-muted-foreground"> — The link contains your session ID and will open the debugger UI</span>
            </li>
            <li className="text-muted-foreground">
              <span className="text-foreground font-medium">Explore the CFG and run analysis</span>
              <span className="text-muted-foreground"> — Use the visual interface to understand and debug your code</span>
            </li>
          </ol>
        </div>

        {/* MCP Config */}
        <div className="space-y-3">
          <div className="flex items-center justify-between">
            <h3 className="text-sm font-medium text-muted-foreground">MCP Configuration</h3>
            <button
              onClick={handleCopy}
              className="inline-flex items-center gap-1.5 text-xs text-muted-foreground hover:text-foreground transition-colors"
            >
              {copied ? (
                <>
                  <Check className="h-3.5 w-3.5" />
                  Copied!
                </>
              ) : (
                <>
                  <Copy className="h-3.5 w-3.5" />
                  Copy
                </>
              )}
            </button>
          </div>
          
          <div className="relative">
            <pre className="bg-card border border-border rounded-lg p-4 text-sm overflow-x-auto">
              <code className="text-muted-foreground">{MCP_CONFIG_SNIPPET}</code>
            </pre>
          </div>
          
          <p className="text-xs text-muted-foreground">
            Replace <code className="bg-muted px-1 py-0.5 rounded">YOUR_BUGPOINT_MCP_SSE_URL</code> with your BugPoint server URL 
            and <code className="bg-muted px-1 py-0.5 rounded">YOUR_LLM_API_KEY</code> with your LLM API key.
          </p>
        </div>

        {/* Footer */}
        <div className="pt-4 border-t border-border text-center">
          <p className="text-sm text-muted-foreground">
            Once your agent calls the BugPoint tool, you'll receive a link with your session ID that opens this debugger UI.
          </p>
        </div>
      </div>
    </div>
  );
}
