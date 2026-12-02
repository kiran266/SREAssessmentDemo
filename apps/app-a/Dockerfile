# Stage 1 has a compiler, because google-cloud-profiler publishes no prebuilt wheel for Python 3.12.
FROM python:3.12 AS build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app

COPY --from=build /install /usr/local
COPY app.py .

# Run as a non-root user.
RUN useradd --system --uid 10001 appuser
USER 10001

EXPOSE 8080
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8080", "--no-access-log"]