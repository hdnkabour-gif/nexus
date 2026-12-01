import {readFile,mkdir,realpath} from 'node:fs/promises';
import {checkStorageWritable} from './server/dist/src/storage/health.js';
if(process.env.STORAGE_DIR!=='/data/files'||process.env.BACKUP_DIR!=='/data/backups'||process.env.BACKUP_KEEP_LOCAL!=='false'||process.env.OFFSITE_KIND!=='s3')throw Error('CLIENT_STORAGE_CONFIGURATION_REFUSED');
const mount=(await readFile('/proc/self/mountinfo','utf8')).split('\n').some(line=>line.split(' ')[4]==='/data');
if(!mount)throw Error('CLIENT_VOLUME_NOT_MOUNTED');
for(const dir of ['/data/files','/data/backups']){await mkdir(dir,{recursive:true,mode:0o700});if(await realpath(dir)!==dir||!await checkStorageWritable(dir))throw Error('CLIENT_VOLUME_NOT_WRITABLE')}
console.log('CLIENT_PERSISTENT_STORAGE_READY');