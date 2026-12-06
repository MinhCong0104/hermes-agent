# Ghép các câu thoại (mp3) vào video Playwright, xuất mp4 H.264 + AAC.
# Usage: python mux_audio.py <video.webm> <out.mp4>
#   <video.webm>.json = {"clips": [[est_start_s, "/path/clip.mp3"], ...], "total": s}  (ghi bởi script quay)
# Mốc mỗi câu lấy từ CHÍNH video: overlay (record_overlay.js) vẽ mã số câu (6 ô 10x4px đen/trắng,
# mép dưới-trái) mỗi lần đổi phụ đề. Khung hình đầu tiên mang mã k = lúc câu k bắt đầu.
# Ô mã được che đen bằng drawbox khi xuất. Đồng hồ máy KHÔNG dùng được (video dài hơn ~5%).
import json, subprocess, sys

raw, out = sys.argv[1], sys.argv[2]
meta = json.load(open(raw + '.json'))
clips = meta['clips']
FPS = 25
buf = subprocess.run(['ffmpeg', '-v', 'error', '-i', raw, '-vf',
                      'fps=%d,crop=60:4:0:ih-4,scale=6:1:flags=area,format=gray' % FPS,
                      '-f', 'rawvideo', '-'], capture_output=True, check=True).stdout
codes = [sum((1 << b) for b in range(6) if buf[i + b] > 128) for i in range(0, len(buf) - 5, 6)]
first = {}
for idx, c in enumerate(codes):
    first.setdefault(c, idx / FPS)
starts = []
for k in range(1, len(clips) + 1):
    if k not in first:
        sys.exit('Không thấy mã câu %d trong video' % k)
    starts.append(first[k])

durs = [float(subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', mp3],
                             capture_output=True, text=True).stdout) for _, mp3 in clips]
for k in range(1, len(starts)):
    if starts[k] < starts[k - 1] + durs[k - 1]:
        print('WARN overlap clip', k, round(starts[k - 1] + durs[k - 1] - starts[k], 2), 's')

inputs, filters = ['-i', raw], ['[0:v]drawbox=x=0:y=ih-4:w=60:h=4:color=black:t=fill[v]']
for i, ((_, mp3), t) in enumerate(zip(clips, starts), 1):
    inputs += ['-i', mp3]
    ms = int(t * 1000)
    filters.append('[%d:a]adelay=%d|%d[a%d]' % (i, ms, ms, i))
mix = ''.join('[a%d]' % i for i in range(1, len(clips) + 1))
filters.append('%samix=inputs=%d:normalize=0,apad[aout]' % (mix, len(clips)))
subprocess.run(['ffmpeg', '-v', 'error', '-y'] + inputs + [
    '-filter_complex', ';'.join(filters), '-map', '[v]', '-map', '[aout]',
    '-c:v', 'libopenh264', '-b:v', '1800k', '-pix_fmt', 'yuv420p', '-r', '25',   # đổi sang libx264 nếu có
    '-c:a', 'aac', '-b:a', '96k', '-shortest', '-movflags', '+faststart', out], check=True)
print('MUXED', out, 'video %.1fs, %d clips' % (len(codes) / FPS, len(clips)))
print('starts', [round(s, 1) for s in starts])
