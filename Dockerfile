FROM python:3.12-slim
WORKDIR /app
COPY pyproject.toml .
COPY personOS ./personOS
RUN pip install --no-cache-dir . && useradd --create-home service
USER service
ENV PERSONOS_HOST=0.0.0.0
CMD ["personOS-api"]
