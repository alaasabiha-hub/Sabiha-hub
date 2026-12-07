import { validPinPermissions } from '../cashier-pin/permissions.ts';

Deno.test('manager discount approval PIN does not require cashier sales permission', () => {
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
    max_discount_percent: 0,
    max_discount_amount: 0,
  };

  if (!validPinPermissions(permissions)) throw new Error('approval-only PIN was rejected');
});

Deno.test('cashier permission can be false when another PIN capability is granted', () => {
  if (!validPinPermissions({ cashier: false, loyalty_redemption_approval: true })) {
    throw new Error('approval-only PIN was rejected');
  }
});

Deno.test('PIN capabilities still require at least one enabled permission', () => {
  if (validPinPermissions({ cashier: false, manager_discount_approval: false })) {
    throw new Error('PIN with no enabled capability was accepted');
  }
});

Deno.test('PIN permission validation rejects unknown keys and unsafe discount limits', () => {
  if (validPinPermissions({ cashier: false, manager_discount_approval: true, is_owner: true })) {
    throw new Error('unknown permission key was accepted');
  }
  if (validPinPermissions({ cashier: false, manager_discount_approval: true, max_discount_percent: 101 })) {
    throw new Error('out-of-range discount cap was accepted');
  }
});
