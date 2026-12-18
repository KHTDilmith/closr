import json

with open("option_c_ab_n25_results.json", "r") as f:
    data = json.load(f)

lines = []
for p in data["pairs"][10:]:  # pairs 11 to 25
    idx = p["pair"]
    ib = f"{p['iperf_before']:.2f}" if p["iperf_before"] > 0 else "NA"
    ia = f"{p['iperf_after']:.2f}" if p["iperf_after"] > 0 else "NA"
    ra = p["res_a"]
    rb = p["res_b"]

    lines.append(
        f"option_c_ab,hotspot,{idx},PC->Phone,baseline_full_copy,5120000,{ra['wall_sec']:.3f},{ra['speed_mbs']:.2f},{ib},{ia},0,Redmi Note 11,6,{ra['wifi_pre']['rssi']},2026-11-10T12:55:00Z\n"
    )
    lines.append(
        f"option_c_ab,hotspot,{idx},PC->Phone,option_c_atomic_rename,5120000,{rb['wall_sec']:.3f},{rb['speed_mbs']:.2f},{ib},{ia},0,Redmi Note 11,6,{rb['wifi_pre']['rssi']},2026-11-10T12:55:00Z\n"
    )

with open("runs.csv", "a") as f:
    f.writelines(lines)

print(f"Appended {len(lines)} records to runs.csv")
