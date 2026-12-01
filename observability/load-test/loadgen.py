"""Traffic generator: a realistic mix of normal, slow, error and CPU-heavy requests.

Usage: python loadgen.py --base-url http://<LB_IP> --duration 180 --workers 4
Standard library only, so it also runs inside the cluster with the app image.
"""

import argparse
import random
import threading
import time
import urllib.error
import urllib.request
from collections import Counter

# (path, weight): most traffic is healthy, with a steady trickle of slow and failing requests.
MIX = [
    ("/a/", 25),
    ("/b/", 20),
    ("/b/items", 15),
    ("/b/items/2", 5),
    ("/a/call-b", 10),
    ("/a/slow", 6),
    ("/b/slow", 4),
    ("/a/error", 4),
    ("/b/error", 3),
    ("/b/items/99", 4),
    ("/a/cpu?ms=150", 4),
]

paths = [p for p, _ in MIX]
weights = [w for _, w in MIX]
counts = Counter()
lock = threading.Lock()


def worker(base_url: str, stop_at: float, pause: float) -> None:
    while time.time() < stop_at:
        path = random.choices(paths, weights)[0]
        try:
            with urllib.request.urlopen(base_url + path, timeout=10) as resp:
                code = resp.status
        except urllib.error.HTTPError as exc:
            code = exc.code
        except Exception:
            code = 0
        with lock:
            counts[code] += 1
        time.sleep(pause * random.uniform(0.5, 1.5))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base-url", required=True)
    parser.add_argument("--duration", type=int, default=180, help="seconds")
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--pause", type=float, default=0.25, help="seconds between requests per worker")
    args = parser.parse_args()

    stop_at = time.time() + args.duration
    threads = [
        threading.Thread(target=worker, args=(args.base_url.rstrip("/"), stop_at, args.pause))
        for _ in range(args.workers)
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()

    total = sum(counts.values())
    print(f"sent {total} requests in {args.duration}s")
    for code, n in sorted(counts.items()):
        print(f"  HTTP {code}: {n}")


if __name__ == "__main__":
    main()
