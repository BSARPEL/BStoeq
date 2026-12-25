# Downloading video and music

[← User guide](../GUIDE.md) · **English** / [Türkçe](downloads.tr.md)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="../images/guide-downloads-en-dark.webp">
    <img src="../images/guide-downloads-en-light.webp" alt="The Downloads page: the link, the choice between video and music with its quality, the folder, and four sample downloads, of which one is running, one is being converted and two are done." width="100%">
  </picture>
</p>

Paste a YouTube video or playlist link under **Settings → Downloads**. Choose the resolution for video, MP3 or M4A for audio, and the folder to save to. Downloads use the local `yt-dlp` tool; audio conversion and stream merging use `ffmpeg`. The [automatic setup](../INSTALL.md#automatic-setup) installs both. If you installed by hand and use Homebrew, add the tools with this command.

```sh
brew install yt-dlp ffmpeg
```

Download only what you are allowed to save: your own videos, freely licensed ones or ones you have permission for. The terms of the site you download from apply.

After installing, press **Settings → Downloads → Check again**. With only `yt-dlp` installed, the app can download videos whose audio and picture are already merged, or ready-made audio files. Converting to MP3 and merging separate audio and video streams need `ffmpeg`.

Next page: [Toolbox](toolbox.md)
