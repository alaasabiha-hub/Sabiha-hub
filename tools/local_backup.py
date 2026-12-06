"""Encrypted LOCAL Supabase DB/Storage backup and isolated restore drill.
Never accepts a hosted endpoint or restores over an existing database.
"""
import argparse,base64,hashlib,io,json,os,re,secrets,subprocess,tarfile,time,urllib.request,urllib.parse
from pathlib import Path
from backup_evidence import restore_evidence,storage_database_metadata_digest,validate_storage_source_inventory

TABLES=['customers','vehicles','staff_profiles','bookings','business_orders','business_invoices','business_catalog_items','business_branches','customer_complaints','employee_service_reviews','business_cashier_shifts','business_payment_events','vehicle_inspections','vehicle_inspection_media','business_printers','business_print_jobs','business_print_attempts','completed_service_reviews']
STORAGE_METADATA_SQL="select jsonb_build_object('buckets',coalesce((select jsonb_agg(to_jsonb(b) order by b.id) from storage.buckets b),'[]'::jsonb),'objects',coalesce((select jsonb_agg(to_jsonb(o) order by o.bucket_id,o.name) from storage.objects o),'[]'::jsonb))::text"

def read_local_storage_target(path,source_base,source_service):
    """Read a separate loopback Storage target without exposing its key."""
    if path.stat().st_mode&0o077:raise ValueError('Storage target status file must have private 0600 permissions')
    status=json.loads(path.read_text())
    base=status.get('API_URL');service=status.get('SERVICE_ROLE_KEY')
    parsed=urllib.parse.urlsplit(base or '')
    if parsed.scheme!='http' or parsed.hostname!='127.0.0.1' or parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment:
        raise ValueError('Storage restore target must be a direct loopback HTTP Supabase endpoint')
    if base.rstrip('/')==source_base.rstrip('/') or not isinstance(service,str) or not service or service==source_service:
        raise ValueError('Storage restore target must be a separate local Supabase stack')
    return base.rstrip('/'),service

def read_local_integrated_target(path,source_base,source_service,source_db_container):
    """Read a separate local Supabase stack used for an integrated restore."""
    if path.stat().st_mode&0o077:raise ValueError('Integrated restore target status file must have private 0600 permissions')
    status=json.loads(path.read_text())
    if not isinstance(status,dict) or set(status)!={'API_URL','SERVICE_ROLE_KEY','DB_CONTAINER'}:
        raise ValueError('Integrated restore target status file must contain only API_URL, SERVICE_ROLE_KEY, and DB_CONTAINER')
    base=status.get('API_URL');service=status.get('SERVICE_ROLE_KEY');container=status.get('DB_CONTAINER')
    parsed=urllib.parse.urlsplit(base or '')
    if parsed.scheme!='http' or parsed.hostname!='127.0.0.1' or parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment:
        raise ValueError('Integrated restore target must be a direct loopback HTTP Supabase endpoint')
    # Supabase CLI's local demo stacks may deliberately emit the same default
    # service-role JWT for every local project. Stack identity is therefore
    # established by the independently validated loopback API URL and database
    # container, not by comparing those demo tokens.
    if (base.rstrip('/')==source_base.rstrip('/') or not isinstance(service,str) or not service
        or not isinstance(container,str)
        or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,127}',container)
        or container==source_db_container):
        raise ValueError('Integrated restore target must be a distinct local stack, service key, and database container')
    return base.rstrip('/'),service,container

def storage_object_metadata_update_sql(snapshot, target_columns):
    """Build a psql script restoring exact source metadata onto uploaded paths."""
    rows=snapshot.get('objects') if isinstance(snapshot,dict) else None
    if not isinstance(rows,list):raise ValueError('Backup Storage object metadata is missing')
    if not rows:return 'select 0::bigint;'
    if not isinstance(target_columns,list) or not target_columns:
        raise ValueError('Target Storage object table columns are unavailable')
    columns=[];generated=set()
    for column in target_columns:
        if not isinstance(column,dict) or not isinstance(column.get('name'),str) or not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*',column['name']):
            raise ValueError('Invalid target Storage object table column metadata')
        name=column['name'];columns.append(name)
        if column.get('generated') is True:generated.add(name)
    if len(columns)!=len(set(columns)):raise ValueError('Duplicate target Storage object table columns')
    expected=set(columns)
    for row in rows:
        if not isinstance(row,dict) or set(row)!=expected:
            raise ValueError('Source and target Storage object metadata schemas differ; refusing partial identity restore')
        if not all(isinstance(row.get(key),str) and row[key] for key in ('id','bucket_id','name')):
            raise ValueError('Source Storage object identity metadata is incomplete')
    if len({row['id'] for row in rows})!=len(rows) or len({(row['bucket_id'],row['name']) for row in rows})!=len(rows):
        raise ValueError('Duplicate source Storage object identities')
    writable=[name for name in columns if name not in generated]
    if not {'id','bucket_id','name'}.issubset(writable):
        raise ValueError('Target Storage object identity columns cannot be restored')
    quoted=lambda name:'"'+name.replace('"','""')+'"'
    assignments=', '.join(quoted(name)+' = source.'+quoted(name) for name in writable)
    serialized=json.dumps(rows,ensure_ascii=False,separators=(',',':'))
    literal="'"+serialized.replace("'","''")+"'::jsonb"
    return ("with source as (select * from jsonb_populate_recordset(null::storage.objects,"+literal+")),\n"
        "updated as (update storage.objects as target set "+assignments+" from source\n"
        "where target.bucket_id=source.bucket_id and target.name=source.name returning target.bucket_id,target.name)\n"
        "select count(*)::bigint from updated;")

def integrated_target_empty_preflight_sql():
    """Require a fresh target while ignoring extension-owned and migration rows."""
    return """do $$declare t record; n bigint; begin
      for t in select ns.nspname schema_name,c.relname table_name
        from pg_class c join pg_namespace ns on ns.oid=c.relnamespace
        where ns.nspname in ('public','private','auth','storage') and c.relkind in ('r','p')
          and not (ns.nspname in ('storage','auth') and c.relname='schema_migrations')
          and not (ns.nspname='storage' and c.relname='migrations')
          and not exists(select 1 from pg_depend d where d.classid='pg_class'::regclass and d.objid=c.oid and d.deptype='e')
      loop
        execute format('select count(*) from %I.%I',t.schema_name,t.table_name) into n;
        if n>0 then raise exception 'Integrated restore target is not empty: %.%',t.schema_name,t.table_name; end if;
      end loop;
    end$$;"""

def _storage_path(kind,bucket,name=None):
    if not isinstance(bucket,str) or not bucket or '/' in bucket or '\\' in bucket:
        raise ValueError('Invalid Storage bucket in backup manifest')
    path='storage/v1/'+kind+'/'+urllib.parse.quote(bucket,safe='')
    if name is not None:
        if not isinstance(name,str) or not name or name.startswith('/') or '\\' in name or any(part in ('','.','..') for part in name.split('/')):
            raise ValueError('Invalid Storage object path in backup manifest')
        path+='/'+urllib.parse.quote(name,safe='/')
    return path

def _storage_request(base,service,path,method='GET',payload=None,body=None,content_type=None):
    headers={'apikey':service,'Authorization':'Bearer '+service}
    data=body
    if payload is not None:
        data=json.dumps(payload).encode();headers['Content-Type']='application/json'
    if content_type:headers['Content-Type']=content_type
    request=urllib.request.Request(base+'/'+path.lstrip('/'),data=data,headers=headers,method=method)
    with urllib.request.urlopen(request,timeout=60) as response:
        raw=response.read()
        return json.loads(raw) if 'json' in response.headers.get('Content-Type','') and raw else raw

def _storage_object_names(bucket,request,include_identity=False):
    names={};visited=set();limit=100
    def collect(prefix=''):
        if prefix in visited:raise ValueError('Repeated Storage folder while listing restore target')
        visited.add(prefix);offset=0
        while True:
            entries=request('POST',_storage_path('object/list',bucket),payload={'prefix':prefix,'limit':limit,'offset':offset,'sortBy':{'column':'name','order':'asc'}})
            if not isinstance(entries,list):raise ValueError('Storage target returned an invalid object listing')
            for entry in entries:
                name=entry.get('name') if isinstance(entry,dict) else None
                if not isinstance(name,str) or not name or '/' in name or name in ('.','..'):
                    raise ValueError('Storage target returned an invalid object name')
                full=prefix+'/'+name if prefix else name
                if entry.get('id'):
                    metadata=dict(entry.get('metadata')) if isinstance(entry.get('metadata'),dict) else {}
                    if include_identity:
                        metadata['object_id']=entry.get('id')
                        metadata['user_metadata']=entry.get('user_metadata')
                    if full in names:raise ValueError('Storage target returned duplicate object paths')
                    names[full]=metadata
                else:
                    collect(full)
            if len(entries)<limit:break
            offset+=limit
    collect()
    return names

def restore_storage_service(saved,read_archive_object,target_base,target_service,request=_storage_request,database_metadata_seeded=False,apply_metadata=None):
    """Restore and verify object bytes against a fresh, separate local Storage service."""
    parsed=urllib.parse.urlsplit(target_base or '')
    if parsed.scheme!='http' or parsed.hostname!='127.0.0.1' or parsed.username or parsed.password or parsed.path or parsed.query or parsed.fragment or not isinstance(target_service,str) or not target_service:
        raise ValueError('Storage restore target must be a direct loopback HTTP Supabase endpoint')
    buckets=saved.get('buckets');objects=saved.get('storage')
    if not isinstance(buckets,list) or not isinstance(objects,list):raise ValueError('Backup manifest has no Storage inventory')
    bucket_ids=set();bucket_configs=[]
    for source in buckets:
        if not isinstance(source,dict):raise ValueError('Invalid Storage bucket in backup manifest')
        bucket=source.get('id');_storage_path('bucket',bucket)
        if bucket in bucket_ids:raise ValueError('Duplicate Storage bucket in backup manifest')
        bucket_ids.add(bucket)
        name=source.get('name',bucket)
        if not isinstance(name,str) or not name:raise ValueError('Invalid Storage bucket name in backup manifest')
        config={'id':bucket,'name':name,'public':source.get('public') is True}
        for key in ('file_size_limit','allowed_mime_types'):
            if source.get(key) is not None:config[key]=source[key]
        bucket_configs.append(config)
    expected=set();archive_names=set();validated=[]
    for item in objects:
        if not isinstance(item,dict):raise ValueError('Invalid Storage object in backup manifest')
        bucket=item.get('bucket');name=item.get('name');archive_name=item.get('archive')
        if bucket not in bucket_ids:raise ValueError('Storage object references an absent bucket')
        object_path=_storage_path('object',bucket,name)
        if (bucket,name) in expected or not isinstance(archive_name,str) or not re.fullmatch(r'objects/[0-9]+',archive_name) or archive_name in archive_names:
            raise ValueError('Invalid or duplicate Storage archive object reference')
        size=item.get('size');checksum=item.get('sha256')
        if not isinstance(size,int) or isinstance(size,bool) or size<0 or not isinstance(checksum,str) or not re.fullmatch(r'[0-9a-f]{64}',checksum):
            raise ValueError('Invalid Storage object size or checksum')
        content=read_archive_object(archive_name)
        if not isinstance(content,bytes) or len(content)!=size or hashlib.sha256(content).hexdigest()!=checksum:
            raise ValueError('Storage archive object failed size or checksum verification')
        metadata=item.get('metadata') if isinstance(item.get('metadata'),dict) else {}
        mime=metadata.get('mimetype')
        if not isinstance(mime,str) or not mime or any(ch in mime for ch in '\r\n'):
            mime='application/octet-stream'
        expected.add((bucket,name));archive_names.add(archive_name);validated.append((item,object_path,mime))
    if len(expected)!=len(objects):raise ValueError('Duplicate Storage manifest object')
    if database_metadata_seeded and not callable(apply_metadata):
        raise ValueError('Integrated restore requires exact database metadata reconciliation after byte upload')
    existing=request(target_base,target_service,'storage/v1/bucket')
    if database_metadata_seeded:
        existing_by_id={row.get('id'):row for row in existing if isinstance(row,dict)} if isinstance(existing,list) else {}
        if len(existing_by_id)!=len(bucket_ids) or set(existing_by_id)!=bucket_ids:
            raise ValueError('Restored database buckets do not match the Storage API target')
        for config in bucket_configs:
            actual=existing_by_id[config['id']]
            if actual.get('name')!=config['name'] or (actual.get('public') is True)!=(config['public'] is True):
                raise ValueError('Restored database bucket identity or settings do not match')
            for field in ('file_size_limit','allowed_mime_types'):
                if field in config and actual.get(field)!=config[field]:
                    raise ValueError('Restored database bucket settings do not match')
        # The restored dump already contains Storage metadata rows, while the
        # fresh target's byte store is empty. Remove those rows through the
        # Storage API (direct SQL DELETE is rejected by Storage's safety
        # trigger), then upload archived bytes and reapply exact source
        # identity/owner/custom metadata below.
        for bucket in bucket_ids:
            list_objects=lambda method,path,payload=None:request(target_base,target_service,path,method,payload=payload)
            existing_names=_storage_object_names(bucket,list_objects)
            names=sorted(existing_names)
            for offset in range(0,len(names),100):
                request(target_base,target_service,_storage_path('object',bucket),'DELETE',
                    payload={'prefixes':names[offset:offset+100]})
            if _storage_object_names(bucket,list_objects):
                raise ValueError('Storage API did not clear restored object metadata before byte upload')
    else:
        if existing!=[]:raise ValueError('Use a fresh empty local Storage restore target; existing buckets are never overwritten')
        for config in bucket_configs:request(target_base,target_service,'storage/v1/bucket','POST',payload=config)
    for item,object_path,mime in validated:
        bucket=item['bucket'];name=item['name'];archive_name=item['archive']
        content=read_archive_object(archive_name)
        if len(content)!=item['size'] or hashlib.sha256(content).hexdigest()!=item['sha256']:
            raise ValueError('Storage archive object changed during restore')
        request(target_base,target_service,object_path,'POST',body=content,content_type=mime)
        copied=request(target_base,target_service,_storage_path('object/authenticated',bucket,name))
        if not isinstance(copied,bytes) or hashlib.sha256(copied).hexdigest()!=item['sha256']:
            raise ValueError('Storage service readback checksum mismatch')
    if database_metadata_seeded:
        if apply_metadata()!=len(objects):
            raise ValueError('Storage database identity, owner, or custom metadata row count mismatch')
    target_names={}
    for bucket in bucket_ids:
        target_names[bucket]=_storage_object_names(bucket,lambda method,path,payload=None:request(target_base,target_service,path,method,payload=payload),include_identity=database_metadata_seeded)
    expected_by_bucket={bucket:{} for bucket in bucket_ids}
    source_objects={(row.get('bucket_id'),row.get('name')):row for row in (saved.get('storage_database_metadata') or {}).get('objects',[])}
    for item,_,mime in validated:
        expected_meta={'mimetype':mime,'size':item['size']}
        if database_metadata_seeded:
            source_row=source_objects.get((item['bucket'],item['name']))
            if not isinstance(source_row,dict):raise ValueError('Restored Storage object identity metadata is missing')
            expected_meta['object_id']=source_row.get('id')
        expected_by_bucket[item['bucket']][item['name']]=expected_meta
    if {bucket:set(rows) for bucket,rows in target_names.items()}!={bucket:set(rows) for bucket,rows in expected_by_bucket.items()}:
        raise ValueError('Storage target object names do not match the archive')
    for bucket,expected_rows in expected_by_bucket.items():
        for name,source_meta in expected_rows.items():
            actual=target_names[bucket][name]
            try:actual_size=int(actual.get('size'))
            except (TypeError,ValueError):actual_size=-1
            if actual_size!=source_meta['size'] or actual.get('mimetype')!=source_meta['mimetype']:
                raise ValueError('Storage service object size or MIME metadata mismatch')
            # Storage's list API exposes object identity and content metadata,
            # but not the database-only user_metadata column. That column is
            # verified by the exact final storage.objects snapshot digest after
            # metadata reconciliation, not by an API field that does not exist.
            if database_metadata_seeded and actual.get('object_id')!=source_meta['object_id']:
                raise ValueError('Storage service object ID did not match the database restore')
    final_buckets=request(target_base,target_service,'storage/v1/bucket')
    if not isinstance(final_buckets,list) or {row.get('id') for row in final_buckets if isinstance(row,dict)}!=bucket_ids:
        raise ValueError('Storage target buckets do not match the archive')
    final_by_id={row['id']:row for row in final_buckets if isinstance(row,dict) and isinstance(row.get('id'),str)}
    for config in bucket_configs:
        actual=final_by_id[config['id']]
        if actual.get('name')!=config['name'] or (actual.get('public') is True)!=(config['public'] is True):
            raise ValueError('Storage target bucket settings do not match the archive')
        for field in ('file_size_limit','allowed_mime_types'):
            if field in config and actual.get(field)!=config[field]:
                raise ValueError('Storage target bucket settings do not match the archive')
    return {'storage_service_readback_verified':True,'storage_service_metadata_verified':True,'storage_service_objects_verified':len(expected),'storage_service_buckets_verified':len(bucket_ids)}

def seal(data,key):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    nonce=secrets.token_bytes(12)
    return b'SABIHA-BACKUP-1\n'+nonce+AESGCM(key).encrypt(nonce,data,b'Sabiha Hub local backup v1')
def unseal(data,key):
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    magic=b'SABIHA-BACKUP-1\n'
    if not data.startswith(magic):raise ValueError('Unsupported backup format')
    nonce=data[len(magic):len(magic)+12]
    return AESGCM(key).decrypt(nonce,data[len(magic)+12:],b'Sabiha Hub local backup v1')

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--status',type=Path,required=True);p.add_argument('--storage-target-status',type=Path,help='Separate empty local Storage service for a bytes-only readback; never use a hosted endpoint');p.add_argument('--integrated-restore-target-status',type=Path,help='Private 0600 status file for a separate, empty local Supabase stack (API_URL, SERVICE_ROLE_KEY, DB_CONTAINER)');p.add_argument('--backup-dir',type=Path,required=True);p.add_argument('--key-file',type=Path,required=True);p.add_argument('--docker',required=True);p.add_argument('--restore-test',action='store_true');a=p.parse_args()
    if (a.storage_target_status or a.integrated_restore_target_status) and not a.restore_test:p.error('restore target status requires --restore-test')
    if a.storage_target_status and a.integrated_restore_target_status:p.error('choose either a bytes-only Storage target or an integrated restore target')
    status=json.loads(a.status.read_text());base=status['API_URL'];service=status['SERVICE_ROLE_KEY']
    source_url=urllib.parse.urlsplit(base)
    if source_url.scheme!='http' or source_url.hostname!='127.0.0.1' or source_url.username or source_url.password or source_url.path or source_url.query or source_url.fragment or not os.environ.get('DOCKER_HOST','').startswith('unix://'):raise SystemExit('Only the isolated local stack is supported')
    storage_target=read_local_storage_target(a.storage_target_status,base,service) if a.storage_target_status else None
    container='supabase_db_supabase-local'
    integrated_target=read_local_integrated_target(a.integrated_restore_target_status,base,service,container) if a.integrated_restore_target_status else None
    a.backup_dir.mkdir(parents=True,exist_ok=True);os.chmod(a.backup_dir,0o700)
    if a.storage_target_status and a.storage_target_status.resolve().is_relative_to(a.backup_dir.resolve()):raise SystemExit('Keep the Storage target status file outside the backup directory')
    if a.integrated_restore_target_status and a.integrated_restore_target_status.resolve().is_relative_to(a.backup_dir.resolve()):raise SystemExit('Keep the integrated target status file outside the backup directory')
    if a.key_file.resolve().is_relative_to(a.backup_dir.resolve()):raise SystemExit('Keep the key outside the backup directory')
    a.key_file.parent.mkdir(parents=True,exist_ok=True)
    if not a.key_file.exists():
        fd=os.open(a.key_file,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'wb') as f:f.write(secrets.token_bytes(32))
    if a.key_file.stat().st_mode&0o077:raise SystemExit('Encryption key must have private 0600 permissions')
    key=a.key_file.read_bytes()
    if len(key)!=32:raise SystemExit('Invalid encryption key')
    def docker(args,data=None):
        result=subprocess.run([a.docker,'exec','-i',container,*args],input=data,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=False)
        if result.returncode:raise RuntimeError('Local container command failed: '+result.stderr.decode(errors='replace')[-1500:])
        return result.stdout
    source_storage_snapshot=docker(['psql','-U','postgres','-d','postgres','-Atqc',STORAGE_METADATA_SQL]).decode()
    source_storage_rows=json.loads(source_storage_snapshot)
    source_storage_metadata=storage_database_metadata_digest(source_storage_snapshot)
    def http(path,payload=None,raw_response=False):
        request=urllib.request.Request(base+'/storage/v1/'+path,data=json.dumps(payload).encode() if payload is not None else None,headers={'apikey':service,'Authorization':'Bearer '+service,'Content-Type':'application/json'})
        with urllib.request.urlopen(request,timeout=30) as response:
            raw=response.read();return raw if raw_response else json.loads(raw) if 'json' in response.headers.get('Content-Type','') else raw
    start=time.monotonic();dump=docker(['pg_dump','-U','postgres','-Fc','-n','public','-n','private','-n','auth','-n','storage','postgres'])
    manifest={'format':3,'created_utc':time.strftime('%Y-%m-%dT%H:%M:%SZ',time.gmtime()),
        'database_sha256':hashlib.sha256(dump).hexdigest(),
        'storage_database_metadata_sha256':source_storage_metadata,
        'storage_database_metadata':source_storage_rows,'storage':[],'buckets':http('bucket')}
    buffer=io.BytesIO()
    def add(archive,name,data):
        info=tarfile.TarInfo(name);info.size=len(data);info.mode=0o600;archive.addfile(info,io.BytesIO(data))
    total=len(dump);api_object_inventory=[]
    with tarfile.open(fileobj=buffer,mode='w:gz') as archive:
        add(archive,'database.dump',dump)
        def collect(bucket,prefix=''):
            nonlocal total
            offset=0
            while True:
                entries=http('object/list/'+urllib.parse.quote(bucket,safe=''),{'prefix':prefix,'limit':100,'offset':offset,'sortBy':{'column':'name','order':'asc'}})
                for entry in entries:
                    name=prefix+('/' if prefix else '')+entry['name']
                    if not entry.get('id'):collect(bucket,name);continue
                    api_object_inventory.append({'bucket':bucket,'name':name,'api_entry':entry})
                    content=http('object/authenticated/'+urllib.parse.quote(bucket,safe='')+'/'+urllib.parse.quote(name,safe='/'),raw_response=True)
                    listed_metadata=entry.get('metadata') if isinstance(entry.get('metadata'),dict) else {}
                    if listed_metadata.get('size') is not None:
                        try:listed_size=int(listed_metadata['size'])
                        except (TypeError,ValueError):raise RuntimeError('Storage returned invalid object size metadata')
                        if listed_size!=len(content):raise RuntimeError('Storage object changed while its backup bytes were read')
                    total+=len(content)
                    if total>512*1024*1024:raise RuntimeError('Local backup exceeds the 512MB memory limit')
                    source_metadata=entry.get('metadata') if isinstance(entry.get('metadata'),dict) else {}
                    metadata={'mimetype':source_metadata['mimetype']} if isinstance(source_metadata.get('mimetype'),str) else {}
                    item={'bucket':bucket,'name':name,'sha256':hashlib.sha256(content).hexdigest(),'size':len(content),'metadata':metadata,'archive':'objects/'+str(len(manifest['storage']))}
                    manifest['storage'].append(item);add(archive,item['archive'],content)
                if len(entries)<100:break
                offset+=100
        for bucket in manifest['buckets']:collect(bucket['id'])
        manifest['source_storage_metadata_match']=validate_storage_source_inventory(
            source_storage_rows,manifest['buckets'],api_object_inventory)
        end_storage_metadata=storage_database_metadata_digest(docker(['psql','-U','postgres','-d','postgres','-Atqc',STORAGE_METADATA_SQL]))
        if end_storage_metadata!=source_storage_metadata:
            raise RuntimeError('Storage bucket/object metadata changed during backup; archive was not published')
        add(archive,'manifest.json',json.dumps(manifest,ensure_ascii=False).encode())
    encrypted=seal(buffer.getvalue(),key);output=a.backup_dir/('sabiha-local-'+time.strftime('%Y%m%dT%H%M%SZ',time.gmtime())+'-'+secrets.token_hex(3)+'.enc')
    fd=os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,'wb') as f:f.write(encrypted)
    report={'encrypted_file':output.name,'encrypted_bytes':len(encrypted),'storage_objects':len(manifest['storage']),'backup_seconds':round(time.monotonic()-start,2)};report.update(restore_evidence(False,False,False))
    # Check authentication as well as confidentiality before considering the archive valid.
    corrupted=bytearray(encrypted);corrupted[-1]^=1
    try:
        from cryptography.exceptions import InvalidTag
        unseal(bytes(corrupted),key);raise AssertionError('Tamper check failed')
    except InvalidTag:pass
    restore_error=None
    try:
        if a.restore_test:
            restore_start=time.monotonic();restored=unseal(output.read_bytes(),key)
            with tarfile.open(fileobj=io.BytesIO(restored),mode='r:gz') as archive:
                saved=json.load(archive.extractfile('manifest.json'));db=archive.extractfile('database.dump').read()
                assert hashlib.sha256(db).hexdigest()==saved['database_sha256']
                for item in saved['storage']:assert hashlib.sha256(archive.extractfile(item['archive']).read()).hexdigest()==item['sha256']
            if integrated_target:
                target_base,target_service,target_container=integrated_target
                container_ids=[]
                for candidate in (container,target_container):
                    inspected=subprocess.run([a.docker,'inspect','--format','{{.Id}}',candidate],stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=False)
                    if inspected.returncode:raise RuntimeError('Could not verify local source and target database containers')
                    container_ids.append(inspected.stdout.decode().strip())
                if not container_ids[0] or container_ids[0]==container_ids[1]:
                    raise ValueError('Integrated restore source and target resolve to the same database container')
                def target_docker(args,data=None):
                    result=subprocess.run([a.docker,'exec','-i',target_container,*args],input=data,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=False)
                    if result.returncode:raise RuntimeError('Integrated local target command failed: '+result.stderr.decode(errors='replace')[-1500:])
                    return result.stdout
                target_docker(['psql','-U','supabase_admin','-d','postgres','-v','ON_ERROR_STOP=1','-c',integrated_target_empty_preflight_sql()])
                target_docker(['psql','-U','supabase_admin','-d','postgres','-v','ON_ERROR_STOP=1','-c',
                    'drop schema if exists public cascade; drop schema if exists private cascade; drop schema if exists auth cascade; drop schema if exists storage cascade;'])
                target_docker(['pg_restore','-U','supabase_admin','--exit-on-error','-d','postgres'],db)
                restored_metadata_text=target_docker(['psql','-U','supabase_admin','-d','postgres','-Atqc',STORAGE_METADATA_SQL]).decode()
                database_storage_rows_match=saved.get('storage_database_metadata_sha256')==storage_database_metadata_digest(restored_metadata_text)
                if not database_storage_rows_match:raise ValueError('Restored integrated target Storage database metadata differs from the encrypted backup')
                source_rows=saved.get('storage_database_metadata')
                if not isinstance(source_rows,dict):raise ValueError('Backup is missing exact Storage owner and custom metadata rows')
                expected_object_count=len(source_rows.get('objects',[]))
                actual_object_count=int(target_docker(['psql','-U','supabase_admin','-d','postgres','-Atc','select count(*) from storage.objects']).decode().strip())
                if actual_object_count!=expected_object_count:raise ValueError('Restored Storage object rows do not match the encrypted backup')
                # Preserve the exact restored Storage metadata in the encrypted
                # manifest. restore_storage_service removes restored records via
                # the Storage API, uploads bytes, and reapplies the source rows.
                report.update(restore_evidence(True,True,True))
                columns_sql="select coalesce(json_agg(jsonb_build_object('name',a.attname,'generated',a.attgenerated<>'' ) order by a.attnum),'[]'::json)::text from pg_attribute a where a.attrelid='storage.objects'::regclass and a.attnum>0 and not a.attisdropped"
                target_columns=json.loads(target_docker(['psql','-U','supabase_admin','-d','postgres','-Atc',columns_sql]).decode())
                restore_metadata_sql=storage_object_metadata_update_sql(source_rows,target_columns)
                def apply_storage_metadata():
                    # Storage's update trigger rewrites updated_at. Disable
                    # only that trigger inside the same transaction so the
                    # archive's exact timestamps are restored; any SQL failure
                    # rolls the trigger change back with the transaction.
                    reconciliation=('BEGIN;\n'
                        'ALTER TABLE storage.objects DISABLE TRIGGER update_objects_updated_at;\n'
                        +restore_metadata_sql+'\n'
                        +'ALTER TABLE storage.objects ENABLE TRIGGER update_objects_updated_at;\n'
                        +'COMMIT;\n')
                    output=target_docker(['psql','-U','supabase_admin','-d','postgres','-v','ON_ERROR_STOP=1','-At','-f','-'],reconciliation.encode()).decode().strip().splitlines()
                    counts=[line.strip() for line in output if re.fullmatch(r'[0-9]+',line.strip())]
                    return int(counts[-1]) if counts else 0
                with tarfile.open(fileobj=io.BytesIO(restored),mode='r:gz') as archive:
                    report.update(restore_storage_service(saved,lambda name:archive.extractfile(name).read(),target_base,target_service,
                        database_metadata_seeded=True,apply_metadata=apply_storage_metadata))
                final_metadata=storage_database_metadata_digest(target_docker(['psql','-U','supabase_admin','-d','postgres','-Atqc',STORAGE_METADATA_SQL]))
                if final_metadata!=saved.get('storage_database_metadata_sha256'):raise ValueError('Final integrated Storage metadata does not match the encrypted source snapshot')
                counts={table:int(target_docker(['psql','-U','supabase_admin','-d','postgres','-Atc','select count(*) from public.'+table]).decode().strip()) for table in TABLES}
                report.update(restore_evidence(True,True,True,
                    storage_service_readback=report['storage_service_readback_verified'],
                    storage_metadata_fidelity=True,
                    storage_service_metadata_verified=report['storage_service_metadata_verified']))
                report.update({'restore_database':'integrated_target_default_database','restore_stack_container':target_container,
                    'restore_seconds':round(time.monotonic()-restore_start,2),'row_counts':counts,'storage_checksums_verified':True,
                    'storage_database_metadata_verified':True,'storage_object_identity_owner_and_custom_metadata_verified':True,'tamper_rejected':True})
            else:
                target='restore_sabiha_'+secrets.token_hex(6)
                # createdb fails if the database exists; there is no overwrite/drop path.
                docker(['createdb','-U','supabase_admin','-T','template0',target])
                docker(['psql','-U','supabase_admin','-d',target,'-v','ON_ERROR_STOP=1','-c','drop schema public;'])
                docker(['pg_restore','-U','supabase_admin','--exit-on-error','-d',target],db)
                counts={}
                for table in TABLES:
                    counts[table]=int(docker(['psql','-U','supabase_admin','-d',target,'-Atc','select count(*) from public.'+table]).decode().strip())
                metadata=json.loads(docker(['psql','-U','supabase_admin','-d',target,'-Atc',"select coalesce(json_agg(json_build_object('bucket',bucket_id,'name',name)),'[]') from storage.objects"]).decode())
                assert {(i['bucket'],i['name']) for i in saved['storage']}=={(i['bucket'],i['name']) for i in metadata},'DB/Storage snapshot mismatch'
                restored_storage_metadata=storage_database_metadata_digest(docker(['psql','-U','supabase_admin','-d',target,'-Atqc',STORAGE_METADATA_SQL]))
                database_storage_rows_match=saved.get('storage_database_metadata_sha256')==restored_storage_metadata
                if not database_storage_rows_match:raise ValueError('Restored Storage bucket/object database metadata differs from the backup')
                report.update(restore_evidence(True,True,database_storage_rows_match));report.update({'restore_database':target,'restore_seconds':round(time.monotonic()-restore_start,2),'row_counts':counts,'storage_checksums_verified':True,'storage_database_metadata_verified':database_storage_rows_match,'tamper_rejected':True})
            if storage_target:
                target_base,target_service=storage_target
                with tarfile.open(fileobj=io.BytesIO(restored),mode='r:gz') as archive:
                    report.update(restore_storage_service(saved,lambda name:archive.extractfile(name).read(),target_base,target_service))
                report.update(restore_evidence(True,True,True,
                    storage_service_readback=report['storage_service_readback_verified'],
                    storage_metadata_fidelity=False,
                    storage_service_metadata_verified=report['storage_service_metadata_verified']))
    except Exception as exc:
        restore_error=exc
        report.update({'restore_verified':False,'restore_error_type':type(exc).__name__})
    result=a.backup_dir/(output.stem+'.report.json');result.write_text(json.dumps(report,indent=2));os.chmod(result,0o600)
    print(json.dumps(report))
    if restore_error:raise SystemExit('Restore verification failed; backup retained and failure report written.')
if __name__=='__main__':main()
