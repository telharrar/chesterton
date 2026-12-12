"""Drive `reg mcp` with the MCP SDK's own stdio client (ADR-0527).

    python _mcp_client.py <calls.json> -- <server argv...>

calls.json is a list of [tool, arguments]. Prints one JSON object: the server's
name, version and instructions, every listed tool with its read-only hint, and
for each call {"error": bool, "value": <parsed JSON or the text>}. The suite
compares those values with what the CLI prints for the same question.
"""
import json
import sys

import anyio
from mcp.client.session import ClientSession
from mcp.client.stdio import StdioServerParameters, stdio_client


async def main(calls, argv):
    params = StdioServerParameters(command=argv[0], args=argv[1:])
    async with stdio_client(params) as streams, ClientSession(*streams) as session:
        init = await session.initialize()
        listed = await session.list_tools()
        out = {
            "server": init.server_info.name,
            "version": init.server_info.version,
            "instructions": init.instructions,
            "tools": {t.name: bool(t.annotations and t.annotations.read_only_hint)
                      for t in listed.tools},
            "calls": [],
        }
        for name, arguments in calls:
            res = await session.call_tool(name, arguments)
            text = "".join(getattr(c, "text", "") for c in res.content)
            try:
                value = json.loads(text)
            except ValueError:
                value = text
            out["calls"].append({"error": bool(res.is_error), "value": value})
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    sep = sys.argv.index("--")
    with open(sys.argv[1]) as fh:
        calls = json.load(fh)
    anyio.run(main, calls, sys.argv[sep + 1:])
