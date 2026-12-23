"""앱 아이콘을 만든다: python3 tools/make_icon.py
Icon Composer(Xcode)로 리퀴드 글래스를 입혀 맥용(mac/assets)과 윈도우용(windows/Ieum.Win/app.ico)을 뽑는다.
고리 두 개가 유리 조각으로 겹치고, 위에서는 오른쪽 고리가, 아래에서는 왼쪽 고리가 앞에 온다.
32픽셀 이하는 뭉개지지 않게 고리를 굵고 크게 한 그림을 따로 쓴다."""
import json, pathlib, shutil, struct, subprocess, tempfile
HERE = pathlib.Path(__file__).resolve().parent.parent
TOOL = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
BIG, SMALL = (198, 96, 256, 20), (232, 134, 300, 22)        # 고리 반지름, 굵기, 두 고리 사이, 틈

def ring(shape, side):
    """고리 하나. 상대 고리가 앞에 오는 쪽 절반은 틈까지 비운다(왼쪽 고리는 위, 오른쪽 고리는 아래)."""
    r, w, d, g = shape
    cx, other = 512 + side * d / 2, 512 - side * d / 2
    c = lambda x, color, width: f'<circle cx="{x}" cy="512" r="{r}" fill="none" stroke="{color}" stroke-width="{width}"/>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs><clipPath id="h"><rect y="{0 if side < 0 else 512}" width="1024" height="512"/></clipPath>'
            f'<mask id="m" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#fff"/><g clip-path="url(#h)">{c(other, "#000", w + g * 2)}</g></mask></defs>'
            f'<g mask="url(#m)">{c(cx, "#fff", w)}</g></svg>')

def same(key, value):
    """맥이 '어두운 아이콘'으로 설정돼 있어도 같은 색을 쓴다(정하지 않으면 바탕이 검게 바뀐다)."""
    return {f"{key}-specializations": [{"value": value}, {"appearance": "dark", "value": value}]}

def document(out, shape, glass):
    shutil.rmtree(out, ignore_errors=True); (out / "Assets").mkdir(parents=True)
    groups = []
    for name, side, rgb in (("left", -1, "1.00000,1.00000,1.00000"), ("right", 1, "0.66275,0.82353,1.00000")):
        (out / "Assets" / f"{name}.svg").write_text(ring(shape, side))
        groups.append({"layers": [{"name": name, "image-name": f"{name}.svg", "glass": True, **same("fill", {"solid": f"extended-srgb:{rgb},1.00000"})}],
                       "shadow": {"kind": "neutral", "opacity": 0.5}, "specular": True, "translucency": {"enabled": glass, "value": 0.5}})
    (out / "icon.json").write_text(json.dumps({**same("fill", {"automatic-gradient": "extended-srgb:0.00000,0.44314,0.89020,1.00000"}),
                                               "groups": groups, "supported-platforms": {"squares": ["macOS"]}}, indent=2))

def export(doc, size, out):
    subprocess.run([TOOL, doc, "--export-image", "--output-file", out, "--platform", "macOS", "--rendition", "Default", "--width", str(size), "--height", str(size), "--scale", "1"], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["sips", "-m", "/System/Library/ColorSync/Profiles/sRGB Profile.icc", out], check=True, stdout=subprocess.DEVNULL)

def main():
    mac = HERE / "mac/assets"; mac.mkdir(exist_ok=True)
    document(mac / "AppIcon.icon", BIG, True)
    with tempfile.TemporaryDirectory() as t:
        t = pathlib.Path(t)
        document(t / "small.icon", SMALL, False)
        # 맥: 유리 아이콘 원본(Assets.car)과 예전 방식 그림(icns)
        subprocess.run(["xcrun", "actool", str(mac / "AppIcon.icon"), "--compile", str(mac), "--platform", "macosx", "--minimum-deployment-target", "14.0",
                        "--app-icon", "AppIcon", "--output-partial-info-plist", str(t / "p.plist")], check=True, stdout=subprocess.DEVNULL)
        images = []
        for n in (16, 20, 24, 32, 40, 48, 64, 128, 256):
            f = t / f"{n}.png"; export(t / "small.icon" if n <= 32 else mac / "AppIcon.icon", n, f); images.append((n, f.read_bytes()))
    # 윈도우 ico: 크기마다 PNG를 그대로 담는다
    at, head, body = 6 + 16 * len(images), struct.pack("<HHH", 0, 1, len(images)), b""
    for n, d in images:
        head += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32, len(d), at + len(body)); body += d
    (HERE / "windows/Ieum.Win/app.ico").write_bytes(head + body)
    print("완료:", mac, "·", "windows/Ieum.Win/app.ico", len(head + body), "바이트")

if __name__ == "__main__": main()
