import { handleClamAvRequest } from "./handler.ts";

// Isolated local acceptance only: invoke a pinned official ClamAV container
// started without a network, published port, or mounted file system.
const container = "sabiha-clamav-qa";
const token = Deno.env.get("RECRUITMENT_CV_SCANNER_TOKEN") ?? "";
if (token.length < 32) throw new Error("A private random scanner token is required");

async function command(args: string[], bytes?: Uint8Array) {
  const child = new Deno.Command("docker", {
    args: ["exec", "-i", container, ...args],
    stdin: bytes ? "piped" : "null",
    stdout: "piped",
    stderr: "piped",
  }).spawn();
  if (bytes) {
    const writer = child.stdin.getWriter();
    await writer.write(bytes);
    await writer.close();
  }
  const result = await child.output();
  return {
    code: result.code,
    stdout: new TextDecoder().decode(result.stdout),
  };
}

Deno.serve({ hostname: "127.0.0.1", port: 8787 }, (request) =>
  handleClamAvRequest(request, {
    token,
    version: async () => {
      const result = await command(["clamscan", "--version"]);
      if (result.code !== 0) throw new Error("ClamAV version unavailable");
      return result.stdout;
    },
    scan: (bytes) => command(["clamdscan", "--stream", "--no-summary", "--stdout", "-"], bytes),
  })
);
