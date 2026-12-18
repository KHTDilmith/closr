import json

with open('phone_to_pc_2ghz_results.json') as f:
    d = json.load(f)

runs_10mb = d['runs_10mb']
pairs_bound = d['pairs_bound']

with open('phone_to_pc_beside_app_10mb.json') as f:
    runs_app = json.load(f)

lines = []
# Part 1: 10 MB single Phone->PC (benchmark_receiver)
for r in runs_10mb:
    run_idx = r['run']
    b = r['bytes_rec']
    w = r['wall_sec']
    s = r['speed_mbs']
    ib = r['iperf_before']
    ia = r['iperf_after']
    line = f"phone_to_pc_benchmark,hotspot_2ghz,{run_idx},Phone->PC,10MB_single,{b},{w:.3f},{s:.2f},{ib:.2f},{ia:.2f},0,Redmi Note 11,6,-30,2026-11-10T18:40:00Z\n"
    lines.append(line)

# Part 2: Bound pairs Phone->PC (benchmark_receiver)
for p in pairs_bound:
    idx = p['pair']
    rf = p['folder']
    rs = p['single']
    ib = p['iperf_before']
    ia = p['iperf_after']
    line_f = f"phone_to_pc_bound,hotspot_2ghz,{idx},Phone->PC,folder_50x100k,{rf['bytes_rec']},{rf['wall_sec']:.3f},{rf['speed_mbs']:.2f},{ib:.2f},{ia:.2f},0,Redmi Note 11,6,-30,2026-11-10T19:15:00Z\n"
    line_s = f"phone_to_pc_bound,hotspot_2ghz,{idx},Phone->PC,single_5.12m,{rs['bytes_rec']},{rs['wall_sec']:.3f},{rs['speed_mbs']:.2f},{ib:.2f},{ia:.2f},0,Redmi Note 11,6,-30,2026-11-10T19:15:00Z\n"
    lines.append(line_f)
    lines.append(line_s)

# Part 3: Beside.exe app comparison
for r in runs_app:
    run_idx = r['run']
    w = r['wall_sec']
    s = r['speed_mbs']
    line = f"phone_to_pc_beside_app,hotspot_2ghz,{run_idx},Phone->PC,10MB_single_beside_app,10485760,{w:.3f},{s:.2f},NA,NA,0,Redmi Note 11,6,-30,2026-11-10T19:23:00Z\n"
    lines.append(line)

with open('runs.csv', 'a', encoding='utf-8') as f:
    f.writelines(lines)

print(f"Appended {len(lines)} lines to runs.csv!")
