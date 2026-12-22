#!/usr/bin/env python3
"""从 BaBe 主机的原图 blob 预生成 640px JPEG 缩略图，供服务端 /thumbnail 接口直接返回。

只读数据库与 blobs；按 sha256 命名输出到 thumbs/<sha>.jpg，原子写入，不改动任何备份数据。
需要 Pillow；HEIC 原图需要 pillow-heif（已安装时自动注册）。
用法：
  python gen_thumbnails.py --db D:/BaBe主机/data/backup.db \
      --blobs D:/BaBe主机/data/blobs --out D:/BaBe主机/data/thumbs
"""
import argparse
import io
import os
import sqlite3
import sys
import tempfile

from PIL import Image, ImageOps

try:
    import pillow_heif
    pillow_heif.register_heif_opener()
except Exception:
    pass  # 无 HEIC 支持时跳过 HEIC 原图，不影响 JPEG/PNG/TIFF


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", required=True)
    ap.add_argument("--blobs", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--size", type=int, default=640)
    ap.add_argument("--quality", type=int, default=82)
    ap.add_argument("--force", action="store_true")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    con = sqlite3.connect("file:" + args.db + "?mode=ro", uri=True)
    rows = con.execute(
        "SELECT DISTINCT sha256 FROM resources WHERE status='ready' "
        "AND type='photo' AND sha256 IS NOT NULL"
    ).fetchall()
    con.close()

    ok = skipped = failed = 0
    problems = []
    for (sha,) in rows:
        dest = os.path.join(args.out, sha + ".jpg")
        if os.path.exists(dest) and not args.force:
            skipped += 1
            continue
        blob = os.path.join(args.blobs, sha[:2], sha + ".bin")
        if not os.path.exists(blob):
            failed += 1
            problems.append((sha, "blob 缺失"))
            continue
        try:
            with Image.open(blob) as im:
                im = ImageOps.exif_transpose(im)
                im.thumbnail((args.size, args.size), Image.Resampling.LANCZOS)
                if im.mode not in ("RGB", "L"):
                    im = im.convert("RGB")
                buf = io.BytesIO()
                im.save(buf, format="JPEG", quality=args.quality, optimize=True)
            fd, tmp = tempfile.mkstemp(dir=args.out, prefix=".thumb-", suffix=".jpg")
            try:
                with os.fdopen(fd, "wb") as f:
                    f.write(buf.getvalue())
                os.replace(tmp, dest)
            except Exception:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                raise
            ok += 1
        except Exception as e:
            failed += 1
            problems.append((sha, str(e)[:120]))

    print(f"ready photo resources: {len(rows)}; generated: {ok}; skipped(existing): {skipped}; failed: {failed}")
    for sha, why in problems[:20]:
        print("  FAIL", sha[:12], why)
    return 1 if failed and ok == 0 else 0


if __name__ == "__main__":
    sys.exit(main())
