import hashlib
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from local_backup import (integrated_target_empty_preflight_sql, read_local_integrated_target,
                          read_local_storage_target, restore_storage_service,
                          storage_object_metadata_update_sql)


class FakeStorage:
    def __init__(self, buckets=None):
        self.buckets = list(buckets or [])
        self.objects = {}
        self.metadata = {}
        self.object_ids = {}
        self.user_metadata = {}
        self.calls = []

    def request(self, base, key, path, method="GET", payload=None, body=None, content_type=None):
        self.calls.append((method, path, payload, content_type))
        if path == "storage/v1/bucket" and method == "GET":
            return list(self.buckets)
        if path == "storage/v1/bucket" and method == "POST":
            if any(row["id"] == payload["id"] for row in self.buckets):
                raise ValueError("bucket already exists")
            self.buckets.append(dict(payload))
            return dict(payload)
        parts = path.split("/")
        if parts[:4] == ["storage", "v1", "object", "list"] and method == "POST":
            bucket = parts[4]
            prefix = payload["prefix"]
            entries = []
            children = set()
            for object_bucket, object_name in self.objects:
                if object_bucket != bucket or (prefix and not object_name.startswith(prefix + "/")):
                    continue
                suffix = object_name[len(prefix) + 1:] if prefix else object_name
                first, separator, _rest = suffix.partition("/")
                if separator:
                    children.add(first)
                else:
                    entries.append({"name": first, "id": self.object_ids[(bucket, object_name)],
                                    "metadata": self.metadata[(bucket, object_name)],
                                    "user_metadata": self.user_metadata.get((bucket, object_name))})
            entries.extend({"name": name, "id": None} for name in children)
            return sorted(entries, key=lambda row: row["name"])
        if parts[:4] == ["storage", "v1", "object", "authenticated"] and method == "GET":
            return self.objects[(parts[4], "/".join(parts[5:]))]
        if parts[:3] == ["storage", "v1", "object"] and len(parts) == 4 and method == "DELETE":
            bucket = parts[3]
            removed = []
            for name in payload["prefixes"]:
                key = (bucket, name)
                if key in self.objects:
                    removed.append({"name": name, "bucket_id": bucket,
                                    "id": self.object_ids.get(key)})
                    self.objects.pop(key, None)
                    self.metadata.pop(key, None)
                    self.object_ids.pop(key, None)
                    self.user_metadata.pop(key, None)
            return removed
        if parts[:3] == ["storage", "v1", "object"] and len(parts) >= 5 and method == "POST":
            bucket = parts[3]
            name = "/".join(parts[4:])
            if (bucket, name) in self.objects:
                raise ValueError("object already exists")
            self.objects[(bucket, name)] = bytes(body)
            self.metadata[(bucket, name)] = {"size": len(body), "mimetype": content_type}
            self.object_ids[(bucket, name)] = "service-generated-id"
            self.user_metadata = getattr(self, "user_metadata", {})
            self.user_metadata[(bucket, name)] = None
            return {"Key": name}
        raise AssertionError(f"Unexpected fake Storage request: {method} {path}")


class LocalStorageRestoreTests(unittest.TestCase):
    def test_target_must_be_separate_loopback_private_status(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "target.json"
            path.write_text(json.dumps({"API_URL": "https://example.test", "SERVICE_ROLE_KEY": "target"}))
            os.chmod(path, 0o600)
            with self.assertRaisesRegex(ValueError, "loopback"):
                read_local_storage_target(path, "http://127.0.0.1:54321", "source")
            path.write_text(json.dumps({"API_URL": "http://127.0.0.1:54321", "SERVICE_ROLE_KEY": "target"}))
            with self.assertRaisesRegex(ValueError, "separate local"):
                read_local_storage_target(path, "http://127.0.0.1:54321", "source")
            with self.assertRaisesRegex(ValueError, "separate local"):
                read_local_storage_target(path, "http://127.0.0.1:54321", "target")
            os.chmod(path, 0o644)
            with self.assertRaisesRegex(ValueError, "0600"):
                read_local_storage_target(path, "http://127.0.0.1:54321", "source")

    def test_integrated_target_requires_private_distinct_local_api_and_database(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "target.json"
            path.write_text(json.dumps({"API_URL": "https://example.test", "SERVICE_ROLE_KEY": "target",
                                        "DB_CONTAINER": "supabase_db_target"}))
            os.chmod(path, 0o600)
            with self.assertRaisesRegex(ValueError, "loopback"):
                read_local_integrated_target(path, "http://127.0.0.1:54321", "source", "supabase_db_source")
            path.write_text(json.dumps({"API_URL": "http://127.0.0.1:54322", "SERVICE_ROLE_KEY": "target",
                                        "DB_CONTAINER": "supabase_db_target"}))
            self.assertEqual(read_local_integrated_target(path, "http://127.0.0.1:54321", "source", "supabase_db_source"),
                             ("http://127.0.0.1:54322", "target", "supabase_db_target"))
            # The Supabase CLI reuses a local demo service-role JWT across
            # local stacks; a distinct loopback API and DB container still
            # prove the restore target is separate.
            path.write_text(json.dumps({"API_URL": "http://127.0.0.1:54322", "SERVICE_ROLE_KEY": "source", "DB_CONTAINER": "supabase_db_target"}))
            self.assertEqual(read_local_integrated_target(path, "http://127.0.0.1:54321", "source", "supabase_db_source"),
                             ("http://127.0.0.1:54322", "source", "supabase_db_target"))
            for change in ({"API_URL": "http://127.0.0.1:54321", "SERVICE_ROLE_KEY": "target", "DB_CONTAINER": "supabase_db_target"},
                           {"API_URL": "http://127.0.0.1:54322", "SERVICE_ROLE_KEY": "target", "DB_CONTAINER": "supabase_db_supabase-local"},
                           {"API_URL": "http://127.0.0.1:54322", "SERVICE_ROLE_KEY": "target", "DB_CONTAINER": "supabase_db_supabase-local;rm"}):
                path.write_text(json.dumps(change))
                with self.assertRaisesRegex(ValueError, "distinct local stack"):
                    read_local_integrated_target(path, "http://127.0.0.1:54321", "source", "supabase_db_supabase-local")
            os.chmod(path, 0o644)
            with self.assertRaisesRegex(ValueError, "0600"):
                read_local_integrated_target(path, "http://127.0.0.1:54321", "source", "supabase_db_source")

    def test_restore_sql_preserves_source_object_identity_owner_and_custom_metadata(self):
        row = {"id": "object-1", "bucket_id": "private", "name": "receipt/a.pdf",
               "owner_id": "owner-1", "metadata": {"size": 12, "mimetype": "application/pdf"},
               "user_metadata": {"purpose": "receipt", "review": "owner's copy"},
               "created_at": "2026-11-28T12:00:00Z", "updated_at": "2026-11-28T12:00:00Z",
               "version": "version-1"}
        columns = [{"name": key, "generated": False} for key in row]
        sql = storage_object_metadata_update_sql({"objects": [row]}, columns)
        self.assertIn('"owner_id" = source."owner_id"', sql)
        self.assertIn('"user_metadata" = source."user_metadata"', sql)
        self.assertIn('"id" = source."id"', sql)
        self.assertIn("owner''s copy", sql)
        self.assertIn("jsonb_populate_recordset(null::storage.objects", sql)
        with self.assertRaisesRegex(ValueError, "schemas differ"):
            storage_object_metadata_update_sql({"objects": [row]}, columns[:-1])

    def test_integrated_restore_preflight_and_target_drop_never_accept_non_loopback(self):
        sql = integrated_target_empty_preflight_sql()
        self.assertIn("Integrated restore target is not empty", sql)

    def test_nested_objects_are_uploaded_then_verified_by_service_readback(self):
        content = b"synthetic inspection image bytes"
        checksum = hashlib.sha256(content).hexdigest()
        manifest = {
            "buckets": [{"id": "private-photos", "name": "private-photos", "public": False}],
            "storage": [{
                "bucket": "private-photos", "name": "cars/before/photo.jpg",
                "sha256": checksum, "size": len(content), "archive": "objects/0",
                "metadata": {"mimetype": "image/jpeg"},
            }],
        }
        service = FakeStorage()
        result = restore_storage_service(
            manifest, lambda _name: content, "http://127.0.0.1:54322", "local-target-key",
            request=service.request,
        )
        self.assertTrue(result["storage_service_readback_verified"])
        self.assertEqual(result["storage_service_objects_verified"], 1)
        self.assertEqual(service.objects[("private-photos", "cars/before/photo.jpg")], content)
        self.assertEqual(service.metadata[("private-photos", "cars/before/photo.jpg")], {"size": len(content), "mimetype": "image/jpeg"})
        self.assertEqual(service.buckets[0]["public"], False)
        self.assertTrue(any(call[0] == "GET" and "/authenticated/" in call[1] for call in service.calls))

    def test_integrated_service_restore_reapplies_and_verifies_database_object_identity(self):
        content = b"synthetic exact owner object"
        source_row = {"id": "source-object-id", "bucket_id": "private", "name": "claims/file.pdf",
                      "owner_id": "source-user", "metadata": {"size": len(content), "mimetype": "application/pdf"},
                      "user_metadata": {"case": "private"}}
        manifest = {"buckets": [{"id": "private", "name": "private", "public": False}],
                    "storage": [{"bucket": "private", "name": "claims/file.pdf", "size": len(content),
                                 "sha256": hashlib.sha256(content).hexdigest(), "archive": "objects/0",
                                 "metadata": {"mimetype": "application/pdf"}}],
                    "storage_database_metadata": {"buckets": [{"id": "private"}], "objects": [source_row]}}
        service = FakeStorage([{"id": "private", "name": "private", "public": False}])

        def apply_source_metadata():
            key = ("private", "claims/file.pdf")
            service.object_ids[key] = source_row["id"]
            service.user_metadata[key] = source_row["user_metadata"]
            return 1

        result = restore_storage_service(manifest, lambda _name: content, "http://127.0.0.1:54322", "local-target-key",
                                         request=service.request, database_metadata_seeded=True,
                                         apply_metadata=apply_source_metadata)
        self.assertTrue(result["storage_service_readback_verified"])
        self.assertTrue(result["storage_service_metadata_verified"])
        self.assertEqual(service.object_ids[("private", "claims/file.pdf")], "source-object-id")
        self.assertEqual(service.user_metadata[("private", "claims/file.pdf")], {"case": "private"})

    def test_integrated_restore_clears_seeded_object_through_storage_api(self):
        content = b"archive object bytes"
        source_row = {"id": "source-object-id", "bucket_id": "private", "name": "claims/file.pdf",
                      "owner_id": "source-user", "metadata": {"size": len(content), "mimetype": "application/pdf"},
                      "user_metadata": {"case": "private"}}
        manifest = {"buckets": [{"id": "private", "name": "private", "public": False}],
                    "storage": [{"bucket": "private", "name": "claims/file.pdf", "size": len(content),
                                 "sha256": hashlib.sha256(content).hexdigest(), "archive": "objects/0",
                                 "metadata": {"mimetype": "application/pdf"}}],
                    "storage_database_metadata": {"buckets": [{"id": "private"}], "objects": [source_row]}}
        service = FakeStorage([{"id": "private", "name": "private", "public": False}])
        key = ("private", "claims/file.pdf")
        service.objects[key] = b"database metadata placeholder"
        service.metadata[key] = {"size": len(content), "mimetype": "application/pdf"}
        service.object_ids[key] = "source-object-id"
        service.user_metadata[key] = {"case": "private"}

        def apply_source_metadata():
            service.object_ids[key] = source_row["id"]
            service.user_metadata[key] = source_row["user_metadata"]
            return 1

        result = restore_storage_service(manifest, lambda _name: content,
            "http://127.0.0.1:54322", "local-target-key", request=service.request,
            database_metadata_seeded=True, apply_metadata=apply_source_metadata)
        self.assertTrue(result["storage_service_readback_verified"])
        self.assertTrue(any(call[0] == "DELETE" and call[1] == "storage/v1/object/private"
                             for call in service.calls))
        self.assertEqual(service.objects[key], content)
        self.assertEqual(service.object_ids[key], "source-object-id")

    def test_corrupt_archive_is_rejected_before_any_target_write(self):
        manifest = {
            "buckets": [{"id": "private-photos", "name": "private-photos"}],
            "storage": [{
                "bucket": "private-photos", "name": "image.jpg", "sha256": "0" * 64,
                "size": 3, "archive": "objects/0",
            }],
        }
        service = FakeStorage()
        with self.assertRaisesRegex(ValueError, "checksum"):
            restore_storage_service(
                manifest, lambda _name: b"bad", "http://127.0.0.1:54322", "local-target-key",
                request=service.request,
            )
        self.assertEqual(service.calls, [])
        self.assertEqual(service.buckets, [])

    def test_manifest_cannot_reference_another_tar_member_as_an_object(self):
        manifest = {
            "buckets": [{"id": "private-photos", "name": "private-photos"}],
            "storage": [{
                "bucket": "private-photos", "name": "image.jpg", "sha256": "0" * 64,
                "size": 3, "archive": "objects/../manifest.json",
            }],
        }
        service = FakeStorage()
        with self.assertRaisesRegex(ValueError, "archive object reference"):
            restore_storage_service(
                manifest, lambda _name: b"bad", "http://127.0.0.1:54322", "local-target-key",
                request=service.request,
            )
        self.assertEqual(service.calls, [])

    def test_nonempty_target_is_never_overwritten(self):
        manifest = {"buckets": [], "storage": []}
        service = FakeStorage([{"id": "keep", "name": "keep"}])
        with self.assertRaisesRegex(ValueError, "fresh empty"):
            restore_storage_service(
                manifest, lambda _name: b"", "http://127.0.0.1:54322", "local-target-key",
                request=service.request,
            )
        self.assertEqual(service.buckets, [{"id": "keep", "name": "keep"}])

    def test_hosted_restore_target_is_rejected_before_network_call(self):
        service = FakeStorage()
        with self.assertRaisesRegex(ValueError, "loopback"):
            restore_storage_service(
                {"buckets": [], "storage": []}, lambda _name: b"",
                "https://hosted.example.test", "service-role",
                request=service.request,
            )
        self.assertEqual(service.calls, [])

    def test_service_readback_mismatch_fails_and_does_not_delete_evidence(self):
        content = b"original"
        item = {"bucket": "safe", "name": "file.bin", "sha256": hashlib.sha256(content).hexdigest(),
                "size": len(content), "archive": "objects/0"}
        service = FakeStorage()
        original_request = service.request

        def altered_readback(base, key, path, method="GET", payload=None, body=None, content_type=None):
            value = original_request(base, key, path, method, payload, body, content_type)
            if method == "GET" and "/authenticated/" in path:
                return b"changed"
            return value

        with self.assertRaisesRegex(ValueError, "readback checksum"):
            restore_storage_service(
                {"buckets": [{"id": "safe", "name": "safe"}], "storage": [item]},
                lambda _name: content, "http://127.0.0.1:54322", "local-target-key",
                request=altered_readback,
            )
        self.assertEqual(service.objects[("safe", "file.bin")], content)

    def test_service_metadata_mismatch_is_not_reported_as_a_verified_restore(self):
        content = b"correct-bytes"
        item = {"bucket": "safe", "name": "file.bin", "sha256": hashlib.sha256(content).hexdigest(),
                "size": len(content), "archive": "objects/0", "metadata": {"mimetype": "application/octet-stream"}}
        service = FakeStorage()
        original_request = service.request

        def altered_metadata(base, key, path, method="GET", payload=None, body=None, content_type=None):
            value = original_request(base, key, path, method, payload, body, content_type)
            if method == "POST" and "/object/list/" in path:
                for entry in value:
                    if entry.get("id"):
                        entry["metadata"]["size"] += 1
            return value

        with self.assertRaisesRegex(ValueError, "MIME metadata mismatch"):
            restore_storage_service(
                {"buckets": [{"id": "safe", "name": "safe"}], "storage": [item]},
                lambda _name: content, "http://127.0.0.1:54322", "local-target-key",
                request=altered_metadata,
            )


if __name__ == "__main__":
    unittest.main()
