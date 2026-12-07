import { canonicalPinPermissions, validPinPermissions } from '../cashier-pin/permissions.ts';

Deno.test('discount approver PIN is independent from cashier access', () => {
  const permissions = {
    cashier: false,
    booking_management: false,
    invoice_discount: false,
    discount_order: false,
    refunds: false,
    cancel: false,
    price_edit: false,
    manager_discount_approval: true,
    loyalty_redemption_approval: false,
    max_discount_percent: 15,
    max_discount_amount: 300,
  };
  if (!validPinPermissions(permissions)) throw new Error('valid approval-only PIN rejected');

  const stored = canonicalPinPermissions(permissions);
  if (stored.manager_discount_approval !== true) throw new Error('manager approval was dropped');
  if ('cashier' in stored) throw new Error('normalization granted cashier access');
  if (stored.max_discount_percent !== 15 || stored.max_discount_amount !== 300) {
    throw new Error('discount limits were not retained');
  }
});

Deno.test('normalization preserves other explicitly enabled permissions', () => {
  const permissions = {
    cashier: false,
    manager_discount_approval: true,
    loyalty_redemption_approval: true,
    max_discount_percent: 10,
    max_discount_amount: 100,
  };
  const stored = canonicalPinPermissions(permissions);
  if (stored !== permissions) throw new Error('granted capabilities were rewritten');
});

Deno.test('invalid or empty permission sets remain rejected', () => {
  if (validPinPermissions({ cashier: false, manager_discount_approval: false })) {
    throw new Error('empty capability set accepted');
  }
  if (validPinPermissions({ manager_discount_approval: true, is_owner: true })) {
    throw new Error('unknown privilege key accepted');
  }
});
