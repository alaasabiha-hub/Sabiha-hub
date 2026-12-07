const BOOLEAN_PERMISSION_KEYS = new Set([
  'cashier',
  'booking_management',
  'invoice_discount',
  'discount_order',
  'discount_line',
  'refunds',
  'cancel',
  'price_edit',
  'inventory',
  'shift_close',
  'manager_discount_approval',
  'loyalty_redemption_approval',
]);

const NUMERIC_CAPS = new Set(['max_discount_percent', 'max_discount_amount']);

export function validPinPermissions(value: unknown): value is Record<string, unknown> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const permissions = value as Record<string, unknown>;
  const hasCapability = [...BOOLEAN_PERMISSION_KEYS].some((key) => permissions[key] === true);
  if (!hasCapability) return false;

  return Object.entries(permissions).every(([key, enabled]) => {
    if (BOOLEAN_PERMISSION_KEYS.has(key)) return typeof enabled === 'boolean';
    if (NUMERIC_CAPS.has(key)) {
      return typeof enabled === 'number' && Number.isFinite(enabled) && enabled >= 0 &&
        (key === 'max_discount_percent' ? enabled <= 100 : enabled <= 1_000_000);
    }
    return false;
  });
}

/** Keep a manager approval PIN independent from cashier sales access. */
export function canonicalPinPermissions(
  permissions: Record<string, unknown>,
): Record<string, unknown> {
  if (permissions.manager_discount_approval !== true || permissions.cashier === true) {
    return permissions;
  }
  const otherEnabledCapabilities = [...BOOLEAN_PERMISSION_KEYS].some((key) =>
    key !== 'manager_discount_approval' && permissions[key] === true
  );
  if (otherEnabledCapabilities) return permissions;

  return {
    manager_discount_approval: true,
    max_discount_percent: permissions.max_discount_percent ?? 0,
    max_discount_amount: permissions.max_discount_amount ?? 0,
  };
}
