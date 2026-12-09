# Sales CRM API (FastAPI), built from the repository root so a host such as Dokploy needs no path
# settings: Build type = Dockerfile, Dockerfile = "Dockerfile", context = "." (the default).
# The same image as backend/Dockerfile (which deploy/docker-compose.yml uses).
FROM python:3.11-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /srv

COPY backend/requirements.txt .
RUN pip install -r requirements.txt

COPY backend/app ./app

# Never run as root inside the container.
RUN useradd --system --no-create-home crm && chown -R crm /srv
USER crm

EXPOSE 8000

# One worker on purpose: the reminder scheduler (APScheduler) and the rate limiter live inside the
# process, so a second worker would run every scheduled job twice.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--proxy-headers", "--forwarded-allow-ips", "*"]
