import { handleClamAvRequest } from "./handler.ts";

const readCommand = async (args: string[]) => {
  const result = await new Deno.Command("clamscan", {
    args,
    stdin: "null",
    stdout: "piped",
    stderr: "piped",
  }).output();
  return {
    code: result.code,
    stdout: new TextDecoder().decode(result.stdout),
    stderr: new TextDecoder().decode(result.stderr),
  };
};

Deno.serve(
  { hostname: "127.0.0.1", port: 8787 },
  (request) =>
    handleClamAvRequest(request, {
      token: Deno.env.get("RECRUITMENT_CV_SCANNER_TOKEN"),
      version: async () => {
        const result = await readCommand(["--version"]);
        if (result.code !== 0) throw new Error("ClamAV version unavailable");
        return result.stdout;
      },
      scan: async (bytes) => {
        const command = new Deno.Command("clamscan", {
          args: ["--no-summary", "--stdout", "-"],
          stdin: "piped",
          stdout: "piped",
          stderr: "piped",
        }).spawn();
        const writer = command.stdin.getWriter();
        await writer.write(bytes);
        await writer.close();
        const result = await command.output();
        return {
          code: result.code,
          stdout: new TextDecoder().decode(result.stdout),
        };
      },
    }),
);
