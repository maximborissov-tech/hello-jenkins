FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    APP_PORT=8000

WORKDIR /app
COPY app.py .

RUN useradd --system --uid 10001 appuser
USER appuser

EXPOSE 8000

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)" || exit 1

CMD ["python", "app.py"]
