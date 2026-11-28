FROM python:3.12-slim
WORKDIR /app
RUN pip install --no-cache-dir boto3==1.40.76
COPY src/ /app/
ENV PYTHONUNBUFFERED=1
USER 10001:10001
ENTRYPOINT ["python", "/app/k8s_skills.py"]
