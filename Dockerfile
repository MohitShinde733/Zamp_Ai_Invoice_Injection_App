# ---- build backend jar ----
FROM maven:3.9.9-eclipse-temurin-21 AS build
WORKDIR /app
COPY backend/pom.xml .
RUN mvn -q -e -DskipTests dependency:go-offline || true
COPY backend/src ./src
RUN mvn -q -DskipTests package

# ---- get JRE ----
FROM eclipse-temurin:21-jre AS jre

# ---- runtime: postgres + pgvector + python + java + ocr + backend ----
FROM pgvector/pgvector:pg16

# Java
COPY --from=jre /opt/java/openjdk /opt/java/openjdk
ENV JAVA_HOME=/opt/java/openjdk
ENV PATH="$JAVA_HOME/bin:/usr/lib/postgresql/16/bin:$PATH"

# System deps (python + tesseract for fallback OCR + curl for health/debug)
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 python3-pip python3-venv \
    tesseract-ocr tesseract-ocr-eng \
    curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# OCR service deps (system-wide)
COPY ocr-service/requirements.txt /tmp/ocr-requirements.txt
RUN pip3 install --no-cache-dir --break-system-packages --upgrade pip \
    && pip3 install --no-cache-dir --break-system-packages -r /tmp/ocr-requirements.txt \
    && rm /tmp/ocr-requirements.txt

# Non-root user (HF Spaces runs as uid 1000)
RUN useradd -m -u 1000 user \
    && mkdir -p /home/user/app/ocr-service /home/user/data \
    && chown -R user:user /home/user

USER user
ENV HOME=/home/user \
    PATH="/home/user/.local/bin:$PATH"

WORKDIR /home/user/app

# Pre-download RapidOCR models into user's home
RUN python3 -c "from rapidocr_onnxruntime import RapidOCR; RapidOCR()"

# App files
COPY --chown=user ocr-service/app.py ./ocr-service/app.py
COPY --chown=user --from=build /app/target/*.jar ./app.jar
COPY --chown=user start-hf.sh /home/user/start-hf.sh
RUN chmod +x /home/user/start-hf.sh

ENV PORT=7860 \
    SERVER_PORT=7860 \
    STORAGE_MODE=local \
    STORAGE_LOCAL_DIR=/home/user/data/storage \
    PGDATA=/home/user/data/pgdata

EXPOSE 7860

CMD ["/bin/bash", "/home/user/start-hf.sh"]
