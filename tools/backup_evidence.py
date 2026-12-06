"""Evidence labels for the local database/storage archive restore drill."""

import hashlib
import json


def storage_database_metadata_digest(snapshot_output):
    """Hash a canonical JSONB bucket/object snapshot without logging it."""
    if isinstance(snapshot_output,bytes):
        snapshot_output=snapshot_output.decode('utf-8')
    if not isinstance(snapshot_output,str) or not snapshot_output.strip():
        raise ValueError('Storage database metadata snapshot is empty')
    return hashlib.sha256(snapshot_output.strip().encode('utf-8')).hexdigest()


def validate_storage_source_inventory(snapshot, api_buckets, api_objects):
    """Fail closed when the Storage API listing and DB snapshot disagree.

    The database dump is the authority for object identity/ownership metadata;
    the Storage API is the authority for the bytes that can actually be read.
    Comparing both inventories before publishing prevents a checksum-valid
    archive from silently combining two different points in time.
    """
    if isinstance(snapshot, str):
        try:
            snapshot = json.loads(snapshot)
        except json.JSONDecodeError as exc:
            raise ValueError('Storage database metadata is not valid JSON') from exc
    if not isinstance(snapshot, dict) or not isinstance(snapshot.get('buckets'), list) or not isinstance(snapshot.get('objects'), list):
        raise ValueError('Storage database metadata snapshot is incomplete')
    if not isinstance(api_buckets, list) or not isinstance(api_objects, list):
        raise ValueError('Storage API inventory is incomplete')

    def indexed(rows, key, kind):
        result = {}
        for row in rows:
            if not isinstance(row, dict) or not isinstance(row.get(key), str) or not row[key]:
                raise ValueError(f'Invalid {kind} metadata row')
            if row[key] in result:
                raise ValueError(f'Duplicate {kind} metadata row')
            result[row[key]] = row
        return result

    db_buckets = indexed(snapshot['buckets'], 'id', 'Storage bucket')
    api_bucket_map = indexed(api_buckets, 'id', 'Storage API bucket')
    if db_buckets.keys() != api_bucket_map.keys():
        raise ValueError('Storage API buckets do not match database metadata')
    for bucket_id, db_bucket in db_buckets.items():
        api_bucket = api_bucket_map[bucket_id]
        for field in ('name', 'public', 'file_size_limit', 'allowed_mime_types'):
            if field in db_bucket and api_bucket.get(field) != db_bucket[field]:
                raise ValueError('Storage API bucket settings do not match database metadata')

    db_objects = {}
    for row in snapshot['objects']:
        if (not isinstance(row, dict) or not isinstance(row.get('bucket_id'), str)
                or not isinstance(row.get('name'), str) or not row['name']):
            raise ValueError('Invalid Storage object database metadata row')
        key = (row['bucket_id'], row['name'])
        if key in db_objects:
            raise ValueError('Duplicate Storage object database metadata row')
        if row['bucket_id'] not in db_buckets:
            raise ValueError('Storage object references a missing database bucket')
        db_objects[key] = row

    api_object_map = {}
    for entry in api_objects:
        if (not isinstance(entry, dict) or not isinstance(entry.get('bucket'), str)
                or not isinstance(entry.get('name'), str) or not entry['name']
                or not isinstance(entry.get('api_entry'), dict)):
            raise ValueError('Invalid Storage API object metadata row')
        key = (entry['bucket'], entry['name'])
        if key in api_object_map:
            raise ValueError('Duplicate Storage API object row')
        api_object_map[key] = entry['api_entry']
    if db_objects.keys() != api_object_map.keys():
        raise ValueError('Storage API object paths do not match database metadata')

    for key, db_row in db_objects.items():
        api_row = api_object_map[key]
        db_metadata = db_row.get('metadata') if isinstance(db_row.get('metadata'), dict) else {}
        api_metadata = api_row.get('metadata') if isinstance(api_row.get('metadata'), dict) else {}
        if api_row.get('id') is not None and str(api_row['id']) != str(db_row.get('id')):
            raise ValueError('Storage API object identity does not match database metadata')
        for field in ('size', 'mimetype'):
            if field in api_metadata and field in db_metadata:
                if field == 'size':
                    try:
                        equal = int(api_metadata[field]) == int(db_metadata[field])
                    except (TypeError, ValueError):
                        equal = False
                else:
                    equal = api_metadata[field] == db_metadata[field]
                if not equal:
                    raise ValueError(f'Storage API object {field} does not match database metadata')
        if 'user_metadata' in api_row and api_row['user_metadata'] != db_row.get('user_metadata'):
            raise ValueError('Storage API user metadata does not match database metadata')
    return {'storage_buckets_metadata_matched': len(db_buckets), 'storage_object_metadata_matched': len(db_objects)}


def restore_evidence(
    database_restored,
    archive_objects_verified,
    metadata_matches_database,
    storage_service_readback=False,
    storage_metadata_fidelity=False,
    storage_service_metadata_verified=False,
):
    """Separate restored DB metadata from independent Storage service proof."""
    database_restored = database_restored is True
    archive_objects_verified = archive_objects_verified is True
    metadata_matches_database = metadata_matches_database is True
    storage_service_readback = storage_service_readback is True
    storage_metadata_fidelity = storage_metadata_fidelity is True
    storage_service_metadata_verified = storage_service_metadata_verified is True
    database_archive_verified = (
        database_restored
        and archive_objects_verified
        and metadata_matches_database
    )
    return {
        "restore_verified": database_archive_verified,
        "restore_scope": (
            "database_and_storage_object_metadata_readback"
            if database_archive_verified and storage_service_readback and storage_metadata_fidelity
            else "database_and_storage_content_metadata_readback"
            if database_archive_verified and storage_service_readback and storage_service_metadata_verified
            else "database_and_storage_service_bytes_readback"
            if database_archive_verified and storage_service_readback
            else "database_and_storage_archive_metadata"
        ),
        "database_restore_verified": database_restored,
        "storage_archive_integrity_verified": archive_objects_verified,
        "storage_metadata_matches_database": metadata_matches_database,
        "database_storage_rows_verified": metadata_matches_database,
        "storage_service_readback_verified": storage_service_readback,
        "storage_service_content_metadata_verified": storage_service_metadata_verified,
        "storage_object_metadata_fidelity_verified": storage_metadata_fidelity,
        "complete_storage_restore_verified": (
            database_archive_verified and storage_service_readback and storage_metadata_fidelity
        ),
    }
