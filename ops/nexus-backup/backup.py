"""One-shot encrypted NEXUS metadata backup and isolated restore. Never restore over live DB."""
import os, json, hashlib, secrets, tempfile, subprocess, pathlib, shutil, datetime, pwd, sys
from urllib.parse import urlsplit, unquote, parse_qs
import psycopg2
from psycopg2 import sql
import boto3
from botocore.config import Config
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.scrypt import Scrypt

def require(v, label):
    if not v: raise RuntimeError(label)

def command(args, env=None):
    subprocess.run(args, env=env, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=180)

def fingerprint(conn):
    cur=conn.cursor()
    cur.execute("SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY tablename")
    tables=[r[0] for r in cur.fetchall()]
    require(tables and all(t.startswith('nexus_') for t in tables),'unexpected table scope')
    result={}
    for t in tables:
        cur.execute(sql.SQL('SELECT count(*) FROM public.{}').format(sql.Identifier(t)))
        result[t]=cur.fetchone()[0]
    cur.close()
    return result

def key(passphrase,salt):
    return Scrypt(salt=salt,length=32,n=2**15,r=8,p=1).derive(passphrase.encode())

def main():
    os.umask(0o077)
    e=os.environ
    mode=e.get('NEXUS_BACKUP_MODE')
    synthetic=mode=='synthetic'
    require(synthetic or mode=='pre-v3','invalid mode')
    source=e['NEXUS_BACKUP_DATABASE_URL']; u=urlsplit(source)
    host=u.hostname; db=unquote(u.path.lstrip('/'))
    require(u.scheme in ('postgres','postgresql') and host==e['NEXUS_BACKUP_DB_HOST'] and (host.endswith('.railway.internal') or (synthetic and host=='test-db')) and db==e['NEXUS_BACKUP_DB_NAME'] and db not in ('postgres','template0','template1'),'private source identity')
    password=e['NEXUS_BACKUP_PASSPHRASE']
    require(len(password)>=24 and 'PLACEHOLDER' not in password.upper(),'backup passphrase')
    require(synthetic or (e['NEXUS_R2_BUCKET']=='nexus-backups' and e['NEXUS_R2_ENDPOINT']=='https://5454d0860025fd1cef09dd6e5456a634.r2.cloudflarestorage.com'),'dedicated bucket identity')
    with tempfile.TemporaryDirectory(prefix='nexus-backup-') as tmp:
        w=pathlib.Path(tmp); dump=w/'database.dump'; restored=w/'restored.dump'
        # Explicit libpq environment. Never pass a password or URI on a process command line.
        clean={k:v for k,v in e.items() if not k.startswith('PG')}
        pg={**clean,'PGHOST':host,'PGPORT':str(u.port or 5432),'PGDATABASE':db,'PGUSER':unquote(u.username or ''),'PGPASSWORD':unquote(u.password or ''),'PGCONNECT_TIMEOUT':'5','PGSSLMODE':parse_qs(u.query).get('sslmode',['prefer'])[0]}
        conn=psycopg2.connect(source,connect_timeout=5)
        try:
            conn.set_session(isolation_level='REPEATABLE READ',readonly=True)
            cur=conn.cursor()
            cur.execute("SELECT current_database(), current_setting('server_version_num')::int, pg_is_in_recovery()")
            actual,version,replica=cur.fetchone()
            require(actual==db and 180000<=version<190000 and not replica,'source database identity')
            cur.execute("SELECT pg_export_snapshot()")
            snapshot=cur.fetchone()[0]
            counts=fingerprint(conn)
            command(['pg_dump','--format=custom','--snapshot='+snapshot,'--file='+str(dump)],pg)
        finally: conn.close()
        require(0<dump.stat().st_size<=128*1024*1024,'bounded dump size')
        data=dump.read_bytes()
        salt=secrets.token_bytes(16); nonce=secrets.token_bytes(12)
        aad=b'NEXUS-PG18-v1'
        encrypted=b'NEXUS1'+salt+nonce+AESGCM(key(password,salt)).encrypt(nonce,data,aad)
        digest=hashlib.sha256(encrypted).hexdigest()
        prefix='pre-v3/'+datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')+'-'+secrets.token_hex(8)
        if synthetic: downloaded=encrypted
        else:
            s3=boto3.client('s3',endpoint_url=e['NEXUS_R2_ENDPOINT'],region_name='auto',aws_access_key_id=e['NEXUS_R2_ACCESS_KEY_ID'],aws_secret_access_key=e['NEXUS_R2_SECRET_ACCESS_KEY'],config=Config(signature_version='s3v4',s3={'addressing_style':'path'},connect_timeout=5,read_timeout=30,retries={'max_attempts':2}))
            bucket=e['NEXUS_R2_BUCKET']
            s3.put_object(Bucket=bucket,Key=prefix+'/database.dump.aesgcm',Body=encrypted,ContentType='application/octet-stream')
            response=s3.get_object(Bucket=bucket,Key=prefix+'/database.dump.aesgcm')
            downloaded=response['Body'].read(len(encrypted)+1)
        require(hashlib.sha256(downloaded).hexdigest()==digest and downloaded.startswith(b'NEXUS1'),'ciphertext integrity')
        restored.write_bytes(AESGCM(key(password,downloaded[6:22])).decrypt(downloaded[22:34],downloaded[34:],aad))
        require(hashlib.sha256(restored.read_bytes()).digest()==hashlib.sha256(data).digest(),'decrypted dump integrity')
        # Start a separate temporary local PostgreSQL cluster; no source DB writes.
        cluster=w/'cluster'; socket=w/'socket'; socket.mkdir()
        user=pwd.getpwnam('postgres')
        os.chmod(w,0o711); os.chown(socket,user.pw_uid,user.pw_gid)
        cluster.mkdir();os.chown(cluster,user.pw_uid,user.pw_gid)
        bindir='/usr/lib/postgresql/18/bin/'
        local={**clean,'PGHOST':str(socket),'PGPORT':'55432','PGUSER':'postgres','PGDATABASE':'postgres','PGSSLMODE':'disable'}
        command(['runuser','-u','postgres','--',bindir+'initdb','-D',str(cluster),'-A','trust','--no-locale'],clean)
        started=False
        try:
            command(['runuser','-u','postgres','--',bindir+'pg_ctl','-D',str(cluster),'-o',"-c listen_addresses='' -k "+str(socket)+" -p 55432",'-w','start'],clean)
            started=True
            command(['createdb','nexus_restore_drill'],local)
            command(['pg_restore','--exit-on-error','--single-transaction','--no-owner','--no-privileges','--dbname=nexus_restore_drill',str(restored)],local)
            check=psycopg2.connect(host=str(socket),port=55432,user='postgres',dbname='nexus_restore_drill')
            try: require(fingerprint(check)==counts,'restored row counts')
            finally: check.close()
        finally:
            if started: command(['runuser','-u','postgres','--',bindir+'pg_ctl','-D',str(cluster),'-m','fast','-w','stop'],clean)
        report={'format':'nexus-pg18-aesgcm-v1','sha256':digest,'bytes':len(encrypted),'tables':len(counts),'rows':sum(counts.values()),'restore':'verified','created_at':datetime.datetime.now(datetime.timezone.utc).isoformat(),'acl_note':'Archive preserves ownership/ACL statements; isolated drill skips ACL replay. Production role recovery requires separate review.'}
        if not synthetic:
            s3.put_object(Bucket=bucket,Key=prefix+'/COMPLETE.json',Body=json.dumps(report).encode(),ContentType='application/json')
            require(json.loads(s3.get_object(Bucket=bucket,Key=prefix+'/COMPLETE.json')['Body'].read())==report,'completion marker')
        print('NEXUS_BACKUP_RESTORE_PASS tables='+str(len(counts))+' bytes='+str(len(encrypted)),flush=True)

if __name__=='__main__':
    try: main()
    except Exception as exc:
        # Never print credential-bearing exception text or SQL.
        print('NEXUS_BACKUP_REFUSED '+type(exc).__name__,file=sys.stderr)
        sys.exit(1)
