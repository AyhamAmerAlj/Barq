from PIL import Image, ImageDraw
NAVY, CLOUD, YELLOW = "#0B1538", "#C9D4F5", "#FFD60A"
CIRCLES = [(340,430,140),(510,350,190),(690,440,140)]
BASE = (200,430,830,570)
BOLT = [(550,470),(390,720),(500,720),(440,920),(660,630),(540,630),(620,470)]

img = Image.new("RGB", (4096,4096), NAVY)
d = ImageDraw.Draw(img)
s = lambda *v: [x*4 for x in v]
for x,y,r in CIRCLES: d.ellipse(s(x-r,y-r,x+r,y+r), fill=CLOUD)
d.rounded_rectangle(s(*BASE), radius=280, fill=CLOUD)
d.polygon([(x*4,y*4) for x,y in BOLT], fill=YELLOW, outline=NAVY, width=56)
icon = img.resize((1024,1024), Image.LANCZOS)
icon.save("ios/Barq/Assets.xcassets/AppIcon.appiconset/icon.png")
res = "tv/app/src/main/res/"
icon.resize((192,192), Image.LANCZOS).save(res+"mipmap-xxxhdpi/ic_launcher.png")
icon.resize((96,96), Image.LANCZOS).save(res+"mipmap-xhdpi/ic_launcher.png")
banner = Image.new("RGB",(320,180),NAVY)
banner.paste(icon.resize((180,180), Image.LANCZOS),(70,0))
banner.save(res+"drawable-xhdpi/banner.png")
icon.save("design/logo.png")
svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><rect width="1024" height="1024" fill="{NAVY}"/><g fill="{CLOUD}">'
svg += "".join(f'<circle cx="{x}" cy="{y}" r="{r}"/>' for x,y,r in CIRCLES)
svg += f'<rect x="200" y="430" width="630" height="140" rx="70"/></g><polygon points="{" ".join(f"{x},{y}" for x,y in BOLT)}" fill="{YELLOW}" stroke="{NAVY}" stroke-width="14"/></svg>'
open("design/logo.svg","w").write(svg)
