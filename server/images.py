"""Pictures made smaller for the library, which goes to the iPad: a JPEG no larger than it needs
to be (pictures and place photos), and a crop of a large georeferenced raster (the atlas's
relief). Pillow does it when it's installed; otherwise macOS's own `sips`.
"""
import io
import shutil
import subprocess
import tempfile
from pathlib import Path

try:
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None  # Natural Earth's relief is 16,200 × 8,100: big, but a known file
except ImportError:  # pragma: no cover - the Mac's Python has Pillow; sips is the fallback
    Image = None


def jpeg(data, longest, quality=70):
    """`data` (JPEG, PNG or GIF) as a JPEG whose longer side is at most `longest` pixels, on white
    where it was transparent; (bytes, width, height), or None when it can't be read."""
    if Image is not None:
        try:
            image = Image.open(io.BytesIO(data))
            image.load()
        except Exception:
            return None
        if image.mode in ('RGBA', 'LA', 'P'):
            image = image.convert('RGBA')
            flat = Image.new('RGB', image.size, 'white')
            flat.paste(image, mask=image.split()[-1])
            image = flat
        elif image.mode != 'RGB' and image.mode != 'L':
            image = image.convert('RGB')
        if max(image.size) > longest:
            image.thumbnail((longest, longest), Image.LANCZOS)
        out = io.BytesIO()
        image.save(out, 'JPEG', quality=quality, optimize=True, progressive=True)
        return out.getvalue(), image.size[0], image.size[1]
    return _sips_jpeg(data, longest, quality)


def _sips_jpeg(data, longest, quality):
    sips = shutil.which('sips')
    if not sips:
        return None
    with tempfile.TemporaryDirectory() as temp:
        source, target = Path(temp) / 'in', Path(temp) / 'out.jpg'
        source.write_bytes(data)
        done = subprocess.run([sips, '-Z', str(longest), '-s', 'format', 'jpeg', '-s', 'formatOptions', str(quality),
                               str(source), '--out', str(target)], capture_output=True)
        if done.returncode or not target.exists():
            return None
        size = subprocess.run([sips, '-g', 'pixelWidth', '-g', 'pixelHeight', str(target)], capture_output=True, text=True).stdout
        numbers = [int(line.split(':')[1]) for line in size.splitlines() if ':' in line and line.split(':')[1].strip().isdigit()]
        width, height = (numbers + [0, 0])[:2]
        return target.read_bytes(), width, height


def crop(path, left, top, width, height, quality=82):
    """A rectangle of pixels from a large image file, as a JPEG at full resolution."""
    if Image is not None:
        with Image.open(path) as image:
            part = image.crop((left, top, left + width, top + height)).convert('RGB')
        out = io.BytesIO()
        part.save(out, 'JPEG', quality=quality, optimize=True, progressive=True)
        return out.getvalue()
    sips = shutil.which('sips')
    if not sips:
        raise ValueError('Cropping the relief needs Pillow or macOS’s sips')
    with tempfile.TemporaryDirectory() as temp:
        target = Path(temp) / 'out.jpg'
        subprocess.run([sips, '--cropToHeightWidth', str(height), str(width), '--cropOffset', str(top), str(left),
                        '-s', 'format', 'jpeg', '-s', 'formatOptions', str(quality), str(path), '--out', str(target)],
                       check=True, capture_output=True)
        return target.read_bytes()
