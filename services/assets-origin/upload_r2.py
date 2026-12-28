#!/usr/bin/env python3
"""Upload staged song assets to the Cloudflare R2 asset bucket (song-game).

Reads a staged songs/ tree (per-song <id>/{easy,medium,hard}.json + audio.ogg)
and PUTs each object to the bucket under <KEY_PREFIX>songs/<id>/<file>, with the
right Content-Type. Idempotent: an object already present with the same byte size
is skipped (pass --force to re-put).

Credentials NEVER touch disk or argv. Pipe the R2 env file in on stdin:

    ssh blockle-box 'cat /opt/blockle/secrets/songmoney-r2.env' \
      | SONGS_DIR="$HOME/Library/Application Support/Godot/app_userdata/song.money/songs" \
        BUCKET=song-game python3 upload_r2.py

Env:
    SONGS_DIR   staged songs dir (required)
    BUCKET      target bucket            (default song-game)
    KEY_PREFIX  key prefix               (default "")   e.g. "" → songs/<id>/...
    ONLY        comma-sep song ids to upload (default all)
    FORCE       "1" to re-put existing   (default off)
Creds (from stdin env lines, or real env): R2_ACCOUNT_ID, R2_ACCESS_KEY_ID,
R2_SECRET_ACCESS_KEY.
"""
import sys, os, glob, boto3
from botocore.config import Config
from botocore.exceptions import ClientError

def load_creds():
    creds = {}
    # Parse KEY=VALUE lines piped on stdin (the R2 env file), if any.
    if not sys.stdin.isatty():
        for line in sys.stdin:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            creds[k.strip()] = v.strip().strip('"').strip("'")
    for k in ("R2_ACCOUNT_ID", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY"):
        creds.setdefault(k, os.environ.get(k, ""))
    missing = [k for k in ("R2_ACCOUNT_ID", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY") if not creds[k]]
    if missing:
        sys.exit("missing creds: %s (pipe the R2 env file on stdin)" % ",".join(missing))
    return creds

CT = {".json": "application/json", ".ogg": "audio/ogg"}
FILES = ["easy.json", "medium.json", "hard.json", "audio.ogg"]

def main():
    songs_dir = os.environ.get("SONGS_DIR", "")
    if not songs_dir or not os.path.isdir(songs_dir):
        sys.exit("SONGS_DIR not set or not a dir: %r" % songs_dir)
    bucket = os.environ.get("BUCKET", "song-game")
    prefix = os.environ.get("KEY_PREFIX", "")
    only = set(x for x in os.environ.get("ONLY", "").split(",") if x)
    force = os.environ.get("FORCE") == "1"
    c = load_creds()
    s3 = boto3.client(
        "s3",
        endpoint_url="https://%s.r2.cloudflarestorage.com" % c["R2_ACCOUNT_ID"],
        aws_access_key_id=c["R2_ACCESS_KEY_ID"],
        aws_secret_access_key=c["R2_SECRET_ACCESS_KEY"],
        region_name="auto",
        config=Config(retries={"max_attempts": 5, "mode": "standard"}),
    )

    ids = sorted(os.path.basename(p) for p in glob.glob(os.path.join(songs_dir, "*")) if os.path.isdir(p))
    if only:
        ids = [i for i in ids if i in only]
    up = skip = miss = 0
    for n, sid in enumerate(ids):
        d = os.path.join(songs_dir, sid)
        if not all(os.path.exists(os.path.join(d, f)) for f in FILES):
            miss += 1
            continue
        for f in FILES:
            local = os.path.join(d, f)
            key = "%ssongs/%s/%s" % (prefix, sid, f)
            size = os.path.getsize(local)
            if not force:
                try:
                    head = s3.head_object(Bucket=bucket, Key=key)
                    if head["ContentLength"] == size:
                        skip += 1
                        continue
                except ClientError:
                    pass
            ext = os.path.splitext(f)[1]
            s3.upload_file(local, bucket, key, ExtraArgs={"ContentType": CT.get(ext, "application/octet-stream")})
            up += 1
        if (n + 1) % 20 == 0 or n + 1 == len(ids):
            print("[%d/%d] %s (put=%d skip=%d miss=%d)" % (n + 1, len(ids), sid, up, skip, miss), flush=True)
    print("UPLOAD_DONE bucket=%s songs=%d put=%d skip=%d incomplete=%d" % (bucket, len(ids), up, skip, miss), flush=True)

if __name__ == "__main__":
    main()
