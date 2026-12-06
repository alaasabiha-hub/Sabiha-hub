import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from backup_evidence import restore_evidence, storage_database_metadata_digest, validate_storage_source_inventory


class RestoreEvidenceTests(unittest.TestCase):
    def test_database_and_archive_pass_does_not_claim_storage_service_restore(self):
        evidence = restore_evidence(True, True, True)
        self.assertTrue(evidence['restore_verified'])
        self.assertEqual(evidence['restore_scope'], 'database_and_storage_archive_metadata')
        self.assertTrue(evidence['database_restore_verified'])
        self.assertTrue(evidence['storage_archive_integrity_verified'])
        self.assertTrue(evidence['storage_metadata_matches_database'])
        self.assertFalse(evidence['storage_service_readback_verified'])
        self.assertFalse(evidence['complete_storage_restore_verified'])

    def test_incomplete_database_or_archive_checks_fail_restore_claim(self):
        for values in ((False, True, True), (True, False, True), (True, True, False)):
            with self.subTest(values=values):
                evidence = restore_evidence(*values)
                self.assertFalse(evidence['restore_verified'])
                self.assertFalse(evidence['complete_storage_restore_verified'])

    def test_service_readback_alone_does_not_claim_full_metadata_restore(self):
        evidence = restore_evidence(True, True, True, True)
        self.assertFalse(evidence['complete_storage_restore_verified'])
        self.assertTrue(evidence['storage_service_readback_verified'])
        self.assertFalse(evidence['storage_object_metadata_fidelity_verified'])
        self.assertEqual(evidence['restore_scope'], 'database_and_storage_service_bytes_readback')
        content_metadata = restore_evidence(True, True, True, True, False, True)
        self.assertTrue(content_metadata['storage_service_content_metadata_verified'])
        self.assertFalse(content_metadata['complete_storage_restore_verified'])
        self.assertEqual(content_metadata['restore_scope'], 'database_and_storage_content_metadata_readback')
        complete = restore_evidence(True, True, True, True, True, True)
        self.assertTrue(complete['complete_storage_restore_verified'])
        self.assertEqual(complete['restore_scope'], 'database_and_storage_object_metadata_readback')

    def test_database_storage_fingerprint_is_stable_and_detects_metadata_change(self):
        original = b'{"buckets":[{"id":"photos"}],"objects":[{"name":"a.jpg","owner_id":"u1"}]}'
        same = '{"buckets":[{"id":"photos"}],"objects":[{"name":"a.jpg","owner_id":"u1"}]}\n'
        changed = '{"buckets":[{"id":"photos"}],"objects":[{"name":"a.jpg","owner_id":"u2"}]}'
        self.assertEqual(storage_database_metadata_digest(original), storage_database_metadata_digest(same))
        self.assertNotEqual(storage_database_metadata_digest(original), storage_database_metadata_digest(changed))
        with self.assertRaisesRegex(ValueError, 'empty'):
            storage_database_metadata_digest('   ')

    def test_source_storage_api_inventory_must_match_database_bucket_and_object_metadata(self):
        snapshot = {
            'buckets': [{'id': 'private', 'name': 'private', 'public': False,
                         'file_size_limit': None, 'allowed_mime_types': None}],
            'objects': [{'id': 'object-1', 'bucket_id': 'private', 'name': 'receipt/a.pdf',
                         'owner_id': 'owner-1', 'user_metadata': {'purpose': 'receipt'},
                         'metadata': {'size': 12, 'mimetype': 'application/pdf'}}],
        }
        api_buckets = [{'id': 'private', 'name': 'private', 'public': False}]
        api_objects = [{'bucket': 'private', 'name': 'receipt/a.pdf', 'api_entry': {
            'id': 'object-1', 'user_metadata': {'purpose': 'receipt'},
            'metadata': {'size': 12, 'mimetype': 'application/pdf'},
        }}]
        result = validate_storage_source_inventory(snapshot, api_buckets, api_objects)
        self.assertEqual(result, {
            'storage_buckets_metadata_matched': 1,
            'storage_object_metadata_matched': 1,
        })

    def test_source_storage_inventory_rejects_diverged_ids_sizes_and_missing_objects(self):
        snapshot = {
            'buckets': [{'id': 'private', 'name': 'private', 'public': False}],
            'objects': [{'id': 'object-1', 'bucket_id': 'private', 'name': 'a.pdf',
                         'metadata': {'size': 12, 'mimetype': 'application/pdf'}}],
        }
        buckets = [{'id': 'private', 'name': 'private', 'public': False}]
        row = {'bucket': 'private', 'name': 'a.pdf', 'api_entry': {
            'id': 'object-1', 'metadata': {'size': 12, 'mimetype': 'application/pdf'},
        }}
        for api_row, api_buckets, rows, message in (
            ({**row, 'api_entry': {**row['api_entry'], 'id': 'different'}}, buckets, [row], 'identity'),
            ({**row, 'api_entry': {**row['api_entry'], 'metadata': {'size': 13, 'mimetype': 'application/pdf'}}}, buckets, [row], 'size'),
            ({**row, 'api_entry': {**row['api_entry'], 'metadata': {'size': 12, 'mimetype': 'image/jpeg'}}}, buckets, [row], 'mimetype'),
            ({**row, 'api_entry': {**row['api_entry'], 'user_metadata': {'tag': 'changed'}}}, buckets, [row], 'user metadata'),
            (row, [{'id': 'private', 'name': 'private', 'public': True}], [row], 'bucket settings'),
            (row, buckets, [], 'paths'),
        ):
            with self.subTest(message=message), self.assertRaisesRegex(ValueError, message):
                validate_storage_source_inventory(snapshot, api_buckets, [api_row] if rows else rows)


if __name__ == '__main__':
    unittest.main()
