"""Run the original HW3 mapper over S3 ranges and aggregate pair counts."""
import argparse
import hashlib
import json
import os
import pickle
import shutil
import sys
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory

import common
import config
import mapreduce_skills


def write_object(s3, key, data):
    s3.put_object(Bucket=config.BUCKET, Key=key, Body=data)


def map_chunk(index, chunks, size, header, workdir):
    cid, start, end = chunks[index]
    stats = mapreduce_skills.map_task(
        dict(cid=cid, start=start, end=end, size=size, header=header,
             block=8 << 20, mode="optimized", workdir=workdir,
             reducers=1, attempt=0, fail_chunk=-1, crash="exception")
    )
    # Read the original mapper's own local shuffle file.
    with (Path(workdir) / f"m{cid:04d}.r0.pkl").open("rb") as stream:
        _, pairs, _ = pickle.load(stream)
    return stats, pairs


def report(s3, prefix, totals, rows, matched):
    items = sorted(totals.items(), key=lambda item: (-item[1], item[0]))
    full = mapreduce_skills.rows_to_csv(["skill_1", "skill_2", "count"], items)
    top = mapreduce_skills.rows_to_csv(["skill_1", "skill_2", "count"], items[:10])
    for name, data in (("skills_2.csv", full), ("top10.csv", top)):
        write_object(s3, f"{prefix}/{name}", data)
    peak_file = Path("/sys/fs/cgroup/memory.peak")
    peak = int(peak_file.read_text()) if peak_file.exists() else None
    print(json.dumps(dict(rows=rows, matched=matched, distinct_pairs=len(totals),
                          pair_occurrences=sum(totals.values()), peak_bytes=peak,
                          sha256=hashlib.sha256(full).hexdigest())),
          flush=True)
    print(top.decode(), end="")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("stage", choices=("all", "map", "reduce", "upload", "fetch"))
    parser.add_argument("--prefix", default="results/hw5")
    parser.add_argument("--chunk-mib", type=int, default=64)
    args = parser.parse_args()
    s3 = common.make_s3()
    if args.stage == "upload":
        if config.BUCKET not in {b["Name"] for b in s3.list_buckets()["Buckets"]}:
            s3.create_bucket(Bucket=config.BUCKET)
        with TemporaryDirectory() as temp:
            path = Path(temp) / "dataset.csv"
            with path.open("wb") as stream:
                shutil.copyfileobj(sys.stdin.buffer, stream)
            with path.open("rb") as stream:
                digest = hashlib.file_digest(stream, "sha256").hexdigest()
            s3.upload_file(str(path), config.BUCKET, config.CSV_KEY,
                           ExtraArgs={"Metadata": {"sha256": digest}})
        print(json.dumps(s3.head_object(Bucket=config.BUCKET, Key=config.CSV_KEY),
                         default=str))
        return
    if args.stage == "fetch":
        body = s3.get_object(Bucket=config.BUCKET, Key=args.prefix)["Body"]
        with body:
            shutil.copyfileobj(body, sys.stdout.buffer)
        return

    size = common.object_size(s3, config.BUCKET, config.CSV_KEY)
    if args.chunk_mib < 1:
        parser.error("--chunk-mib must be positive")
    chunks = common.make_chunks(size, args.chunk_mib << 20)
    totals = Counter()
    rows = matched = 0
    with TemporaryDirectory() as workdir:
        if args.stage == "map":
            index = int(os.environ["JOB_COMPLETION_INDEX"])
            header = common.read_header(s3, config.BUCKET, config.CSV_KEY, size)
            stats, pairs = map_chunk(index, chunks, size, header, workdir)
            data = json.dumps([stats, [[*pair, n] for pair, n in pairs.items()]],
                              ensure_ascii=False).encode()
            write_object(s3, f"{args.prefix}/parts/{index}.json", data)
            print(json.dumps(stats))
            return
        if args.stage == "all":
            header = common.read_header(s3, config.BUCKET, config.CSV_KEY, size)
        for index in range(len(chunks)):
            if args.stage == "all":
                stats, pairs = map_chunk(index, chunks, size, header, workdir)
            else:
                body = s3.get_object(Bucket=config.BUCKET,
                                     Key=f"{args.prefix}/parts/{index}.json")["Body"]
                with body:
                    stats, records = json.load(body)
                if stats["cid"] != index:
                    raise ValueError(f"Unexpected chunk ID for index {index}")
                pairs = {(a, b): n for a, b, n in records}
            rows += stats["rows"]
            matched += stats["matched"]
            totals.update(pairs)
    report(s3, args.prefix, totals, rows, matched)


if __name__ == "__main__":
    main()
