/** Safe public mapping for the branch-bound cashier terminal context RPC.
 *
 * A permission denial is the only RPC failure that means the terminal is not
 * approved. Pool/database and Auth failures must never be reported as device
 * revocation, because doing so can prompt unnecessary re-pairing.
 */
export function cashierTerminalContextFailure(errorCode: unknown): {
  status: 401 | 403 | 503;
  error_code: string;
  error: string;
} {
  if (errorCode === "42501") {
    return {
      status: 403,
      error_code: "terminal_not_approved",
      error: "This paired terminal is not active.",
    };
  }
  if (errorCode === "PGRST301" || errorCode === "401") {
    return {
      status: 401,
      error_code: "device_session_expired",
      error: "The cashier device session expired. Retry sign-in.",
    };
  }
  return {
    status: 503,
    error_code: "cashier_service_unavailable",
    error:
      "Cashier sign-in is temporarily unavailable. Device approval was not changed.",
  };
}
