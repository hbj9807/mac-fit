# -*- coding: utf-8 -*-
# 예시 리포트의 한 부분만 남기고 헤드리스 Chrome으로 찍은 뒤 아래 여백을 잘라 낸다.
import subprocess, sys, os
from PIL import Image, ImageChops
src_dir, out_dir, work = sys.argv[1], sys.argv[2], sys.argv[3]
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SHOTS = {  # 이름: 남길 요소를 고르는 JS
  "verdicts": "[...m.children].filter(c=>c.tagName=='SECTION'&&c.querySelector('.qs')).map(c=>{c.querySelector('.qs details').open=true;return c})",
  "compare": "[document.getElementById('d-buy')]",
  "when": "(()=>{const d=document.getElementById('d-when');setTimeout(()=>{['pt','ps'].forEach(i=>document.getElementById(i).style.display='none')},300);return [d]})()",
  "slow": "(()=>{const d=document.getElementById('d-slow');setTimeout(()=>{d.querySelectorAll('tbody tr').forEach((r,i)=>{if(i>=6)r.remove()})},300);return [d]})()",
}
for lang, f in [("en", "sample_en.html"), ("ko", "sample.html")]:
    html = open(os.path.join(src_dir, f), encoding="utf-8").read()
    for name, pick in SHOTS.items():
        js = ("<script>addEventListener('load',()=>setTimeout(()=>{const m=document.getElementById('m');"
              f"const keep={pick};keep.forEach(k=>{{if(k.tagName=='DETAILS')k.open=true}});"
              "[...m.children].forEach(c=>{if(!keep.includes(c))c.style.display='none'});"
              "document.querySelector('footer').style.display='none';"
              "m.style.paddingTop='0';document.body.style.paddingTop='12px'},200))</script>")
        page = os.path.join(work, f"{name}_{lang}.html")
        open(page, "w", encoding="utf-8").write(html.replace("</body>", js + "</body>"))
        png = os.path.join(work, f"{name}_{lang}_raw.png")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2",
                        "--window-size=900,2600", "--virtual-time-budget=4000", "--force-prefers-reduced-motion",
                        "--blink-settings=preferredColorScheme=1", f"--screenshot={png}", "file://" + page],
                       check=True, capture_output=True)
        im = Image.open(png).convert("RGB")
        bg = Image.new("RGB", im.size, im.getpixel((2, im.height - 2)))
        box = ImageChops.difference(im, bg).getbbox()
        bottom = min(im.height, box[3] + 48) if box else im.height
        out = os.path.join(out_dir, f"report-{name}-{lang}.png")
        im.crop((0, 0, im.width, bottom)).save(out, optimize=True)
        print(out, im.width, bottom)
