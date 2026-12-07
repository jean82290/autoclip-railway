# AutoClip on Railway

[AutoClip](https://github.com/zhouxiaoka/autoclip) is the open-source alternative to OpusClip: give it a long video (podcast, interview, course, stream recording) and it finds the best moments, cuts them into short clips with burned-in captions, titles and covers, ready for TikTok, YouTube Shorts and Instagram Reels. This repository packages it for [Railway](https://railway.com) as one service with a volume.

<p align="center"><img src="assets/icon.png" width="96" alt=""></p>

## What this template adds

| | AutoClip's own Docker setup | This template |
|---|---|---|
| Web app | No login: anyone with the URL can read the API keys saved in its settings and start jobs on your bill | Login with a generated password (works in Safari and on iPhone too) |
| REST API | Open | Behind a generated key (`x-api-key` header or Bearer token), for n8n, Make or your own code |
| Services | Five containers sharing folders (app, worker, beat, Redis, Flower). Railway cannot share a volume between services | One service: app, worker, beat and a private broker, all on one volume at `/data` |
| Job broker | Redis published on port 6379 | Valkey on `127.0.0.1` only |
| Version | Whatever is on `main` when you build | Pinned release (v1.7.0) |
| Example project | Bundles a 9-minute excerpt of a third-party YouTube interview | Removed |
| Settings, projects, clips | Kept in three host folders | Kept on the volume; survive redeploys |

## Deploy

1. Deploy the template on Railway. Nothing needs to be filled in; you can paste an LLM API key there if you already have one.
2. Open the service's public URL. Log in as `admin` with the `WEBUI_PASSWORD` value from the service's **Variables** tab.
3. In **Settings**, choose your AI provider (OpenAI, Gemini, DeepSeek, Qwen, Kimi, GLM, Grok, or any OpenAI-compatible endpoint such as OpenRouter), paste its key, press **Test connection** and save.
4. Videos without subtitles also need speech recognition. In **Settings**, pick a cloud speech provider (fast), or install local Whisper or SenseVoice from there (it is kept on the volume, but transcribing on a CPU is slow). If you already have an `.srt` file, upload it with the video and no speech recognition is needed.
5. Upload a video or paste a link, pick your platforms and press **Generate**.

## Variables

All are optional. The template generates the two secrets for you.

| Variable | Default | What it does |
|---|---|---|
| `WEBUI_USERNAME` | `admin` | Login name for the web app |
| `WEBUI_PASSWORD` | generated | Login password for the web app |
| `AUTOCLIP_ACCESS_KEY` | generated | Key for the REST API, sent as `x-api-key: <key>` or `Authorization: Bearer <key>` |
| `LLM_PROVIDER` | *(web app setting)* | `openai`, `gemini`, `deepseek`, `dashscope`, `kimi`, `glm`, `grok`, ... |
| `API_MODEL_NAME` | | Model name, spelled the way your provider spells it |
| `API_OPENAI_API_KEY` | | Key for `openai` or any OpenAI-compatible provider |
| `OPENAI_BASE_URL` | | Only for an OpenAI-compatible provider other than OpenAI (OpenRouter, a proxy...) |
| `API_GEMINI_API_KEY` | | Key for `gemini` |
| `UPLOAD_POST_API_KEY`, `UPLOAD_POST_USER` | | Optional publishing to TikTok, Instagram, YouTube Shorts and X through [Upload-Post](https://upload-post.com) |
| `AUTOCLIP_WORKER_CONCURRENCY` | `2` | How many jobs run at the same time. Each one needs CPU and RAM |
| `REDIS_URL` | built in | Point to your own Redis or Valkey instead of the built-in broker |

AutoClip's other variables (see its [env.example](https://github.com/zhouxiaoka/autoclip/blob/main/env.example)) are passed through as they are. Empty variables are ignored. A provider saved in the web app's Settings takes precedence over the `LLM_*` and `API_*` variables, so those only set the starting point.

If you deploy this repository without the template and leave `WEBUI_PASSWORD` or `AUTOCLIP_ACCESS_KEY` empty, a value is generated on the first start, printed once in the deploy logs and kept on the volume.

## Using the API

Interactive documentation is at `/docs` on your domain (log in, or send the key). Every call needs the key:

```bash
# Upload a video (and its subtitles, if you have them). Processing starts on its own.
curl -X POST "https://<your-domain>/api/v1/projects/upload" \
  -H "x-api-key: $AUTOCLIP_ACCESS_KEY" \
  -F video_file=@episode.mp4 -F srt_file=@episode.srt -F project_name="Episode 12"

# Follow the project until its status is "completed"
curl -H "x-api-key: $AUTOCLIP_ACCESS_KEY" "https://<your-domain>/api/v1/projects/<project-id>"

# List the clips, then download one
curl -H "x-api-key: $AUTOCLIP_ACCESS_KEY" "https://<your-domain>/api/v1/clips/?project_id=<project-id>"
curl -H "x-api-key: $AUTOCLIP_ACCESS_KEY" -o clip.mp4 "https://<your-domain>/api/v1/clips/<clip-id>/download"
```

From another service in the same Railway project (n8n, for example), use the private network instead of the public domain: `http://${{AutoClip.RAILWAY_PRIVATE_DOMAIN}}:${{AutoClip.PORT}}`, with the same key.

## Good to know

- **YouTube links.** YouTube often refuses downloads from data-centre addresses such as Railway's, so a YouTube link can fail here even when it works on your computer. Uploading the file always works; other sites' links usually do.
- **CPU and memory.** Cutting and rendering run on FFmpeg and are CPU and RAM hungry. Railway's Hobby plan or higher is recommended. Lower `AUTOCLIP_WORKER_CONCURRENCY` to `1` to use less memory.
- **Disk space.** Uploaded videos and clips stay on the volume until you delete the project in the web app. Railway's Hobby plan gives a volume 5 GB; you can grow it in the volume's settings.
- **Uploads.** Large uploads take as long as your connection needs; for multi-gigabyte files, a link is often faster.
- **Your API keys** are stored in AutoClip's settings on the volume. The login keeps them away from visitors; anyone you give the login or the access key to can see and use them.
- **What you publish is yours to answer for.** Only clip videos you have the right to reuse, and check each platform's rules.

## How it is built

- `Dockerfile` downloads the pinned AutoClip release by commit, runs `scripts/prepare-source.sh` on it (which removes the third-party example media and the web app's buttons that opened it, and fails the build if the release layout changed), builds the web app with upstream's own lock file, and installs the Python dependencies pinned by upstream's `requirements.txt`.
- `entrypoint.sh` fixes the volume's ownership, drops root, resolves the login and the access key, and supervises five processes: Valkey, the AutoClip app (FastAPI), its Celery worker and Celery beat, and Caddy. If one stops, the container stops and Railway restarts it.
- `Caddyfile` is the only public listener. Everything else listens on `127.0.0.1`.
- `scripts/smoke-test.sh <url> <webui-password> <access-key>` checks a deployment's login, cookie, key and origin protection from your computer, without making clips.

## Updating AutoClip

Change `AUTOCLIP_VERSION` and `AUTOCLIP_COMMIT` at the top of the `Dockerfile` to a newer [release](https://github.com/zhouxiaoka/autoclip/releases) and redeploy. Your settings, projects and clips on the volume are kept.

## License and credits

AutoClip is Copyright (c) 2024 AutoClip Team and MIT-licensed. The packaging in this repository is MIT-licensed too. `NOTICE` lists what was changed and the licenses of the other components.

This is a community template. It is not affiliated with or endorsed by the AutoClip project or by OpusClip.
