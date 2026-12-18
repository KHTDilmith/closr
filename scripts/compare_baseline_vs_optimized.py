import json
import statistics

with open("baseline_results_v020.json") as f:
    base = json.load(f)
with open("optimized_results_v030.json") as f:
    opt = json.load(f)

print("=" * 95)
print(f"{'WORKLOAD':<25} | {'BASELINE MED':<14} | {'OPTIMIZED MED':<14} | {'SPEEDUP':<10} | {'LATENCY REDUCTION'}")
print("=" * 95)

summary_table = []

for k in ["pc_to_phone_10mb", "pc_to_phone_5mb", "pc_to_phone_50_small", "phone_to_pc_10mb", "phone_to_pc_5mb", "phone_to_pc_50_small"]:
    b_stat = base[k]["stats"]
    o_stat = opt[k]["stats"]
    
    b_wall = b_stat["wall_median"]
    o_wall = o_stat["wall_median"]
    
    b_speed = b_stat["speed_median"]
    o_speed = o_stat["speed_median"]
    
    speedup = b_wall / o_wall if o_wall > 0 else 0.0
    latency_red_pct = ((b_wall - o_wall) / b_wall) * 100.0 if b_wall > 0 else 0.0
    
    print(f"{k:<25} | {b_wall:6.2f}s ({b_speed:4.2f} MB/s) | {o_wall:6.2f}s ({o_speed:4.2f} MB/s) | {speedup:6.2f}x   | {latency_red_pct:+6.1f}%")
    summary_table.append({
        "workload": k,
        "base_wall_median": b_wall,
        "opt_wall_median": o_wall,
        "base_speed_median": b_speed,
        "opt_speed_median": o_speed,
        "speedup": round(speedup, 2),
        "latency_red_pct": round(latency_red_pct, 1)
    })

print("=" * 95)

with open("comparison_report.json", "w") as f:
    json.dump(summary_table, f, indent=2)
