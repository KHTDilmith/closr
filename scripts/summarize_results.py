import json
with open("baseline_results_v020.json") as f:
    d = json.load(f)
print("=== CLEAN BASELINE SUMMARY (v0.2.0) ===")
for k, v in d.items():
    st = v["stats"]
    print(f"{k:25}: Wall Med={st['wall_median']:6.2f}s (Min={st['wall_min']:6.2f}s, Max={st['wall_max']:6.2f}s), Speed Med={st['speed_median']:6.3f} MB/s (Mean={st['speed_mean']:6.3f} MB/s)")
