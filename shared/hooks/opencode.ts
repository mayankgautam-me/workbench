// Observer only; no input, result or permission modification.
import { homedir } from "node:os";
import { join } from "node:path";
import { execFile } from "node:child_process";
import { Plugin } from "@opencode/plugin";
const record = (event: string) => new Promise<void>(resolve => {
  execFile("python3", [join(homedir(), ".workbench/shared/hooks/observe.py"), "opencode", event], {timeout: 2000}, () => resolve());
});
export default {
  ...Plugin.define({
    id: "workbench.lifecycle",
    async setup(ctx) {
      const before = await ctx.tool.hook("execute.before", () => record("tool_before"));
      const after = await ctx.tool.hook("execute.after", event => record(event.status === "error" ? "tool_error" : "tool_after"));
      const controller = new AbortController();
      const lifecycle = {
        "session.created": "session_start",
        "session.deleted": "session_end",
        "session.execution.started": "turn_start",
        "session.execution.succeeded": "turn_end",
        "session.execution.failed": "turn_end",
        "session.execution.interrupted": "interrupt",
      } as const;
      void (async () => {
        try {
          for await (const event of ctx.event.subscribe({
            types: Object.keys(lifecycle) as (keyof typeof lifecycle)[], signal: controller.signal
          })) await record(lifecycle[event.type]);
        } catch { /* observe-only: never interrupt the provider */ }
      })();
      return async () => { controller.abort(); await before.dispose(); await after.dispose(); };
    },
  }),
  async server() {
    return {
      "tool.execute.before": async () => record("tool_before"),
      "tool.execute.after": async () => record("tool_after"),
      "chat.message": async () => record("turn_start"),
      event: async ({ event }: { event: { type: string } }) => {
        const lifecycle: Record<string,string> = {"session.created":"session_start","session.deleted":"session_end","session.idle":"turn_end"};
        if (lifecycle[event.type]) await record(lifecycle[event.type]);
      },
    };
  },
};
