import { cashierTerminalContextFailure } from "../cashier-pin/terminal_context_failures.ts";

function assert(value: unknown, message: string): asserts value {
  if (!value) throw new Error(message);
}

Deno.test("only the explicit terminal permission denial means terminal not approved", () => {
  const denied = cashierTerminalContextFailure("42501");
  assert(denied.status === 403, "real terminal denial must remain forbidden");
  assert(
    denied.error_code === "terminal_not_approved",
    "terminal denial is explicit",
  );

  const poolTimeout = cashierTerminalContextFailure("PGRST003");
  assert(
    poolTimeout.status === 503,
    "pool timeouts must be transient server failures",
  );
  assert(
    poolTimeout.error_code === "cashier_service_unavailable",
    "pool timeout is not revocation",
  );
  assert(
    !poolTimeout.error.toLowerCase().includes("not active"),
    "timeout must not imply revocation",
  );

  const unknown = cashierTerminalContextFailure("XX000");
  assert(
    unknown.status === 503,
    "unknown RPC failures must fail closed as unavailable",
  );
  assert(
    unknown.error_code !== "terminal_not_approved",
    "unknown errors must not request re-pairing",
  );
});

Deno.test("expired Auth session requests refresh without changing terminal approval", () => {
  const expired = cashierTerminalContextFailure("PGRST301");
  assert(
    expired.status === 401,
    "expired Auth context should request session refresh",
  );
  assert(
    expired.error_code === "device_session_expired",
    "client can preserve pairing and refresh",
  );
  assert(
    !expired.error.toLowerCase().includes("not active"),
    "expired Auth is not device revocation",
  );
});
