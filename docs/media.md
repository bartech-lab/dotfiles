# Media Functions

Image and video processing utilities.

## optimize-images

Batch optimize JPEG and PNG images for web.

```bash
optimize-images [path] [--lossless]
```

**Arguments:**
- `path` - Directory or file to optimize (defaults to current directory)
- `--lossless` - Use lossless PNG optimization only

**Default behavior:**
- Aggressive optimization
- Parallel processing for speed
- PNGs → pngquant (quality 80-90) then oxipng; transparency is kept, the format never changes
- JPEGs → cjpegli optimized when installed (~30% smaller at q85); mozjpeg cjpeg otherwise
- Output in same directory with smart `-opt` suffixing (no `optimized/` folder)

**Lossless mode:**
- PNGs → oxipng optimized (preserves transparency)
- JPEGs → cjpegli when installed, mozjpeg otherwise

**Examples:**
```bash
optimize-images                    # Optimize all images in current dir
optimize-images ./assets          # Optimize specific directory
optimize-images photo.jpg         # Optimize single file
optimize-images ./assets --lossless  # Lossless PNG optimization
```

**Requirements:**
- `mozjpeg` (provides `cjpeg`) - JPEG optimization
- optional: `cjpegli` (jpegli) - preferred automatically when present; not yet in Homebrew
- `oxipng` - PNG optimization
- `pngquant` - PNG quantization

**Performance:**
- Processes multiple images simultaneously (4 workers)
- Uses parallel workers for JPEG and PNG batches

**File naming:**
- Original files are preserved (never overwritten)
- JPEG/JPG sources → `name-opt.jpg` / `name-opt.jpeg`
- PNG sources → `name-opt.png` (default and lossless mode)
- Existing targets auto-increment (`name-opt2.jpg`, `name-opt3.jpg`, ...)

## video-remux

Losslessly remux videos to MP4 container.

```bash
video-remux [path] [--subdir]
```

**Arguments:**
- `path` - Directory or file to remux (defaults to current directory)
- `--subdir` - Create `mp4/` subdirectory (legacy behavior)

**Supported formats:**
- MOV → MP4 (lossless remux)
- MKV → MP4 (lossless remux)
- AVI → MP4 (lossless remux)
- FLV → MP4 (lossless remux)
- WEBM → MP4 (remux when possible, otherwise H.264/AAC conversion)
- Animated WEBP → MP4 (H.264 conversion)

**What it does:**
- MOV/MKV/AVI: no re-encoding (preserves quality)
- MOV/MKV/AVI: copies video/audio streams
- MOV/MKV/AVI: changes container only
- MOV/MKV/AVI: much faster than re-encoding
- WEBM: tries lossless stream copy first, falls back to H.264/AAC if needed
- Animated WEBP: converts frames to MP4 (cannot be losslessly remuxed)

**File naming:**
- Same basename with `.mp4`; `.mp4` sources are not remuxed

**Examples:**
```bash
video-remux                   # Remux all videos in current dir
video-remux ./recordings      # Remux specific directory
video-remux video.mov         # Remux single file (outputs video.mp4)
video-remux --subdir          # Use mp4/ subdirectory
```

**Output:**
- By default: same directory, smart naming
- With `--subdir`: creates `mp4/` directory
- Original files preserved

## video-encode-cpu

High-quality H.265 CPU encoding.

```bash
video-encode-cpu [path] [--subdir]
```

**Arguments:**
- `path` - Directory to encode (defaults to current directory)
- `--subdir` - Create `encoded/` subdirectory (legacy behavior)

**Codec:** libx265 (H.265/HEVC)

**Quality:** Best possible, slower processing

**Use case:**
- Archival storage
- When quality matters more than speed
- Scenes with lots of detail/motion

**File naming:**
- Sources: `.mov`, `.mp4`, `.mkv`, `.avi`
- Source files with non-MP4 extension → same basename with `.mp4`
- Source files with `.mp4` extension → basename with `-h265.mp4` suffix
- An `.mp4` beside a same-name `.mov`/`.mkv`/`.avi` is treated as an earlier output and skipped
- Two sources that would write the same output (`a.mov` and `a.mkv`): the first in name order is encoded, the other is reported as skipped

**Examples:**
```bash
video-encode-cpu              # Encode all videos in current dir
video-encode-cpu ./videos     # Encode specific directory
video-encode-cpu --subdir     # Use encoded/ subdirectory
```

**Output:**
- By default: same directory, smart naming
- With `--subdir`: creates `encoded/` directory
- H.265 codec for better compression

## video-encode-gpu

Fast H.265 GPU encoding: Apple VideoToolbox on macOS, NVENC or VAAPI on Linux.

```bash
video-encode-gpu [path] [--subdir]
```

**Arguments:**
- `path` - Directory to encode (defaults to current directory)
- `--subdir` - Create `encoded/` subdirectory (legacy behavior)

**Codec:** hardware accelerated H.265
- macOS: `hevc_videotoolbox`
- Linux with `nvidia-smi`: `hevc_nvenc`
- Other Linux: `hevc_vaapi`

**Quality:** Good, very fast processing

**Use case:**
- Quick encoding
- Screen recordings
- When speed matters more than max quality

**File naming:**
- Sources: `.mov`, `.mp4`, `.mkv`, `.avi`
- Source files with non-MP4 extension → same basename with `.mp4`
- Source files with `.mp4` extension → basename with `-h265.mp4` suffix
- An `.mp4` beside a same-name `.mov`/`.mkv`/`.avi` is treated as an earlier output and skipped
- Two sources that would write the same output (`a.mov` and `a.mkv`): the first in name order is encoded, the other is reported as skipped

**Examples:**
```bash
video-encode-gpu              # Encode all videos in current dir
video-encode-gpu ./recordings # Encode specific directory
video-encode-gpu --subdir     # Use encoded/ subdirectory
```

**Output:**
- By default: same directory, smart naming
- With `--subdir`: creates `encoded/` directory
- H.265 codec, hardware accelerated

## video-encode-av1

10-bit AV1 GPU encoding with NVIDIA NVENC.

```bash
video-encode-av1 [path] [--subdir]
```

**Arguments:**
- `path` - Directory to encode (defaults to current directory)
- `--subdir` - Create `av1/` subdirectory

**Codec:** `av1_nvenc` (needs an NVIDIA RTX 40xx or 50xx; exits 1 without `nvidia-smi`), audio AAC 192k stereo

**Sources:** `.mov`, `.mp4`, `.mkv`; `*-av1.mp4` files are skipped

**File naming:**
- Source files with non-MP4 extension → same basename with `.mp4`
- Source files with `.mp4` extension → basename with `-av1.mp4` suffix
- With `--subdir`: `av1/<basename>.mp4`
- An existing output is never overwritten

## ytdl

yt-dlp with concurrent fragment downloads for faster HLS/DASH streaming.

```bash
ytdl <url> [extra yt-dlp args...]
```

**What it does:**
- Downloads 16 fragments in parallel (`-N 16`)
- Retries failed fragments indefinitely
- Uses 10MB HTTP chunk size to bypass CDN throttling
- Forces IPv4 for connection stability
- Best for: Twitch VODs, HLS livestream archives, DASH streams

**Example:**
```bash
ytdl https://www.twitch.tv/videos/2769023499
ytdl -f "bestvideo+bestaudio" https://www.youtube.com/watch?v=...
```

## video-to-gif

Convert videos to optimized animated GIF with hardware acceleration and duplicate frame removal.

```bash
video-to-gif <input.mp4> [output.gif] [fps] [width]
```

**Arguments:**
- `input.mp4` - Input video file (required)
- `output.gif` - Output filename (optional, defaults to `<input>.gif`)
- `fps` - Frames per second (optional, defaults to 12)
- `width` - Width in pixels (optional, defaults to 420)

**Features:**
- Hardware acceleration (VideoToolbox on macOS)
- Duplicate frame removal (mpdecimate)
- Optimized palette with diff mode
- Prevents overwriting existing files

**Examples:**
```bash
video-to-gif demo.mp4                    # demo.gif, 12fps, 420px
video-to-gif demo.mp4 animation.gif      # Custom name
video-to-gif demo.mp4 output.gif 30      # 30fps
video-to-gif demo.mp4 output.gif 15 720  # 15fps, 720px width
```

**Use case:**
- Documentation
- GitHub issues/comments
- Quick demos

**Tips:**
- Lower FPS = smaller file
- Lower width = smaller file
- For short clips only (GIFs get huge)

## Performance Comparison

| Function | Speed | Quality | Use Case |
|----------|-------|---------|----------|
| `video-remux` | Instant | 100% (no change) | Container swap only |
| `video-encode-gpu` | Fast | Good | Screen recordings |
| `video-encode-cpu` | Slow | Best | Archival storage |

## Batch Processing

Each media function processes a whole directory. They are zsh functions, so `find -exec` cannot call them; loop in the shell instead:

```bash
# Process entire directory
optimize-images ./assets

# Process several directories
for d in ./day1 ./day2; do video-encode-cpu "$d"; done
```

## Output Directories

| Function | Default Output | With `--subdir` flag |
|----------|----------------|---------------------|
| `optimize-images` | Same directory* | N/A |
| `video-remux` | Same directory* | `mp4/` |
| `video-encode-*` | Same directory* | `encoded/` |

\* Smart naming: media outputs stay in-place and avoid overwrites with suffixes (`-opt`, `-remuxed`, `-h265`, with numeric fallback when needed)

## Troubleshooting

### optimize-images produces empty files

**Cause:** PATH order - mozjpeg's cjpeg must come before jpeg-turbo's

**Fix:**
```bash
# Check which cjpeg is first
which -a cjpeg
# Should show: /opt/homebrew/opt/mozjpeg/bin/cjpeg

# Add to ~/.zshrc BEFORE /opt/homebrew/bin
path=(
  "/opt/homebrew/opt/mozjpeg/bin"
  "/opt/homebrew/bin"
  ...
)
```

### "command not found" errors

```bash
# Install missing dependencies
brew bundle --file=~/dotfiles/Brewfile

# Or manually:
brew install ffmpeg mozjpeg oxipng pngquant
```

### Slow performance

- `optimize-images` runs 4 workers by default
- For very large batches, consider splitting into chunks
- GPU encoding is much faster for video

## Requirements

All tools are installed via Brewfile:

```ruby
# Media processing
brew "ffmpeg"       # Video/image processing
brew "mozjpeg"      # JPEG optimization

# Image optimization tools
brew "oxipng"       # PNG optimizer
brew "pngquant"     # PNG quantizer
```

## Alternatives

### Shutter Encoder

Installed via cask for GUI encoding (a front end for FFmpeg):
```bash
open -a "Shutter Encoder"
```

### FFmpeg directly

For custom encoding:
```bash
# Example: custom bitrate
ffmpeg -i input.mov -c:v libx264 -b:v 5M output.mp4
```

## Future Enhancements

Possible additions:
- `video-concat` - Concatenate videos
- `video-trim` - Trim video segments
- `optimize-video` - Two-pass encoding for max compression
- `image-resize` - Batch resize images
- `image-convert` - Format conversion (WebP, AVIF)
