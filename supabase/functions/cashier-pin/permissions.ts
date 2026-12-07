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

/**
 * PIN capability validation is separate from employee permissions. In
 * particular, a manager PIN may be approval-only: `cashier: false` is valid
 * when at least one approval capability is true.
 */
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
