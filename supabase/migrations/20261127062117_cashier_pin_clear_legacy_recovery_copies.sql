begin;

-- Retire legacy decryptable copies while preserving every active PIN verifier,
-- employee record and audit row. PIN authentication continues to use pin_hash.
update private.cashier_worker_pins
set pin_ciphertext=null
where pin_ciphertext is not null;

commit;
