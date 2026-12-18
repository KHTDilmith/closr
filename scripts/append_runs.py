import json

with open('option_c_ab_results.json') as f:
    data = json.load(f)

lines = []
for p in data['pairs']:
    idx = p['pair']
    ra = p['res_a']
    rb = p['res_b']
    lines.append(f"option_c_ab,hotspot,{idx},PC->Phone,baseline_full_copy,5120000,{ra['wall_sec']:.3f},{ra['speed_mbs']:.2f},NA,NA,0,Redmi Note 11,6,{ra['wifi_pre']['rssi']},2026-11-10T12:20:00Z")
    lines.append(f"option_c_ab,hotspot,{idx},PC->Phone,option_c_atomic_rename,5120000,{rb['wall_sec']:.3f},{rb['speed_mbs']:.2f},NA,NA,0,Redmi Note 11,6,{rb['wifi_pre']['rssi']},2026-11-10T12:20:00Z")

with open('runs.csv', 'a', encoding='utf-8') as f:
    for l in lines:
        f.write(l + '\n')
print(f'Appended {len(lines)} records to runs.csv')
