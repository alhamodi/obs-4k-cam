FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    HOST=0.0.0.0 \
    PORT=9440 \
    DISABLE_PARENT_WATCHDOG=1

WORKDIR /app

COPY web/server /app/web/server
COPY web/pwa /app/web/pwa

RUN useradd --create-home --uid 10001 obscam \
    && chown -R obscam:obscam /app

USER obscam

EXPOSE 9440

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python3 -c "import os,urllib.request; urllib.request.urlopen(f'http://127.0.0.1:{os.environ.get(\"PORT\",\"9440\")}/healthz', timeout=3).read()"

CMD ["python3", "/app/web/server/signaling_server.py"]
