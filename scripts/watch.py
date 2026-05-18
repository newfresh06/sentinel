"""Sentinelle : N requetes en parallele sur une URL cible, notif ntfy si la reponse change."""
import json
import os
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

TARGET_URL = os.environ.get("TARGET_URL", "")
EXPECTED_TEXT = os.environ.get("EXPECTED_TEXT", "")
SPINS = int(os.environ.get("SPINS", "500"))
WORKERS = int(os.environ.get("WORKERS", "20"))
NTFY_TOPIC = os.environ.get("NTFY_TOPIC", "")


def hit():
    req = urllib.request.Request(TARGET_URL, headers={"User-Agent": "Mozilla/5.0"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        return json.loads(resp.read())


def notify(title, message, priority=5, tags="bell"):
    if not NTFY_TOPIC:
        print("[warn] NTFY_TOPIC not set, skipping notification")
        return
    req = urllib.request.Request(
        f"https://ntfy.sh/{NTFY_TOPIC}",
        data=message.encode("utf-8"),
        headers={"Title": title, "Priority": str(priority), "Tags": tags},
        method="POST",
    )
    try:
        urllib.request.urlopen(req, timeout=10)
        print("[notif] sent")
    except Exception as e:
        print(f"[notif] error: {e}")


def safe_hit(_):
    try:
        return ("ok", hit())
    except Exception as e:
        return ("err", str(e))


def main():
    if not TARGET_URL:
        print("[fatal] TARGET_URL not set")
        sys.exit(1)

    anomalies = []
    errors = 0
    ok = 0

    with ThreadPoolExecutor(max_workers=WORKERS) as ex:
        for status, result in ex.map(safe_hit, range(SPINS)):
            if status == "ok":
                ok += 1
                if not EXPECTED_TEXT or result.get("text") != EXPECTED_TEXT:
                    anomalies.append(result)
            else:
                errors += 1

    print(f"requests={SPINS} ok={ok} anomalies={len(anomalies)} errors={errors}")

    if anomalies:
        first = anomalies[0]
        msg = (
            f"{len(anomalies)}/{ok} unexpected responses!\n\n"
            f"First:\n{json.dumps(first, ensure_ascii=False, indent=2)}"
        )
        notify("Target changed!", msg, priority=5, tags="rotating_light,bell")
        print("--- ANOMALIES ---")
        print(json.dumps(anomalies, ensure_ascii=False, indent=2))
    elif ok == 0:
        notify(
            "Sentinel: aucune reponse",
            f"errors={errors}/{SPINS} - le serveur ne repond plus du tout, a verifier",
            priority=3,
            tags="warning",
        )
    elif errors > SPINS // 2:
        notify(
            "Sentinel: beaucoup d'erreurs",
            f"errors={errors}/{SPINS} ({int(errors*100/SPINS)}%) - probleme reseau ou rate-limit ?",
            priority=3,
            tags="warning",
        )


if __name__ == "__main__":
    main()
