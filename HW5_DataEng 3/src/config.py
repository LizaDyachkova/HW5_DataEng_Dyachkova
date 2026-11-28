"""S3 environment shared by the original HW3 mapper and Kubernetes wrapper."""
import os

ENDPOINT = os.getenv("S3_ENDPOINT", "http://rustfs:9000")
ACCESS_KEY = os.getenv("RUSTFS_ACCESS_KEY")
SECRET_KEY = os.getenv("RUSTFS_SECRET_KEY")
REGION = "us-east-1"
BUCKET = "hh-lake"
CSV_KEY = "it_vacancies_2024.csv"
