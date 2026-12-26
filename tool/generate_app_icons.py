#!/usr/bin/env python3
"""Gera a logo PNG do Pino e os ícones Android/iOS a partir do JPEG oficial."""

from __future__ import annotations

import sys
from collections import deque
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_SRC = ROOT / 'assets/icon/pino-logo.png'
PETROL = (15, 76, 92)  # #0F4C5C
BG_THRESH = 48

ANDROID_LAUNCHER = {
    'mipmap-mdpi': 48,
    'mipmap-hdpi': 72,
    'mipmap-xhdpi': 96,
    'mipmap-xxhdpi': 144,
    'mipmap-xxxhdpi': 192,
}

# Foreground adaptativo: 108 dp. Conteúdo da logo ~53% do quadrado;
# 86% do canvas deixa os pinos dentro da zona segura (66%).
ANDROID_FOREGROUND = {
    'drawable-mdpi': 108,
    'drawable-hdpi': 162,
    'drawable-xhdpi': 216,
    'drawable-xxhdpi': 324,
    'drawable-xxxhdpi': 432,
}
FOREGROUND_SCALE = 0.86

ANDROID_SPLASH = {
    'drawable-mdpi': 192,
    'drawable-hdpi': 288,
    'drawable-xhdpi': 384,
    'drawable-xxhdpi': 576,
    'drawable-xxxhdpi': 768,
}

IOS_ICONS = {
    'Icon-App-20x20@1x.png': 20,
    'Icon-App-20x20@2x.png': 40,
    'Icon-App-20x20@3x.png': 60,
    'Icon-App-29x29@1x.png': 29,
    'Icon-App-29x29@2x.png': 58,
    'Icon-App-29x29@3x.png': 87,
    'Icon-App-40x40@1x.png': 40,
    'Icon-App-40x40@2x.png': 80,
    'Icon-App-40x40@3x.png': 120,
    'Icon-App-60x60@2x.png': 120,
    'Icon-App-60x60@3x.png': 180,
    'Icon-App-76x76@1x.png': 76,
    'Icon-App-76x76@2x.png': 152,
    'Icon-App-83.5x83.5@2x.png': 167,
    'Icon-App-1024x1024@1x.png': 1024,
}

IOS_LAUNCH = {
    'LaunchImage.png': 200,
    'LaunchImage@2x.png': 400,
    'LaunchImage@3x.png': 600,
}


def flatten_background(img: Image.Image) -> Image.Image:
    """Troca o fundo sólido (com artefato JPEG) pelo petrol oficial, sem tocar nos pinos."""
    out = img.convert('RGB').copy()
    px = out.load()
    width, height = out.size
    bg = px[0, 0]
    visited = bytearray(width * height)
    queue: deque[tuple[int, int]] = deque()
    seeds = ((0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1))
    for x, y in seeds:
        queue.append((x, y))
        visited[y * width + x] = 1

    def near_bg(color: tuple[int, int, int]) -> bool:
        return (
            abs(color[0] - bg[0])
            + abs(color[1] - bg[1])
            + abs(color[2] - bg[2])
            <= BG_THRESH
        )

    while queue:
        x, y = queue.popleft()
        px[x, y] = PETROL
        for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
            if 0 <= nx < width and 0 <= ny < height:
                idx = ny * width + nx
                if visited[idx]:
                    continue
                if near_bg(px[nx, ny]):
                    visited[idx] = 1
                    queue.append((nx, ny))
    return out


def resize_rgb(img: Image.Image, size: int) -> Image.Image:
    return img.resize((size, size), Image.Resampling.LANCZOS).convert('RGB')


def save_rgb(img: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.convert('RGB').save(path, format='PNG', optimize=True)


def padded(img: Image.Image, canvas: int, scale: float) -> Image.Image:
    inner = max(1, int(round(canvas * scale)))
    logo = resize_rgb(img, inner)
    out = Image.new('RGB', (canvas, canvas), PETROL)
    offset = (canvas - inner) // 2
    out.paste(logo, (offset, offset))
    return out


def main() -> None:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_SRC
    if not src.exists():
        raise SystemExit(
            f'Logo não encontrada: {src}\n'
            'Passe o JPEG/PNG oficial: python3 tool/generate_app_icons.py caminho/logo.jpg',
        )

    logo = flatten_background(Image.open(src))
    source = ROOT / 'assets/icon/pino-logo.png'
    save_rgb(resize_rgb(logo, 1024), source)
    print(f'fonte {source}')

    android_res = ROOT / 'android/app/src/main/res'
    for folder, size in ANDROID_LAUNCHER.items():
        save_rgb(resize_rgb(logo, size), android_res / folder / 'ic_launcher.png')
        save_rgb(resize_rgb(logo, size), android_res / folder / 'ic_launcher_round.png')

    for folder, size in ANDROID_FOREGROUND.items():
        save_rgb(
            padded(logo, size, FOREGROUND_SCALE),
            android_res / folder / 'ic_launcher_foreground.png',
        )

    for folder, size in ANDROID_SPLASH.items():
        save_rgb(resize_rgb(logo, size), android_res / folder / 'splash_logo.png')

    ios_icons = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    for name, size in IOS_ICONS.items():
        save_rgb(resize_rgb(logo, size), ios_icons / name)

    ios_launch = ROOT / 'ios/Runner/Assets.xcassets/LaunchImage.imageset'
    for name, size in IOS_LAUNCH.items():
        save_rgb(resize_rgb(logo, size), ios_launch / name)

    print('ícones Android e iOS gerados')


if __name__ == '__main__':
    main()
