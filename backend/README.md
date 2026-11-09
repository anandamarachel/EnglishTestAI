# English Day Backend (FastAPI)

AI-assisted English practice application backend.

FastAPI application API for the four English practice modules. This setup provides infrastructure: PostgreSQL, SQLAlchemy, Alembic, environment-based configuration, health checks, tests, and Docker.

## Structure

```text
backend/
├── app/
│   ├── main.py          # Application factory and entry point
│   ├── api/             # Versioned routes and health checks
│   ├── core/            # Configuration
│   ├── db/              # Models and database sessions
│   └── modules/         # Business modules
├── alembic/             # Database migrations
├── tests/               # Test suites
├── scripts/init_env.py  # Local environment setup
├── .env.example
├── Dockerfile
├── compose.yaml
├── Makefile
├── alembic.ini
├── pyproject.toml
└── uv.lock
```

## Requirements

- Python 3.12+ (or 3.14) and [uv](https://docs.astral.sh/uv/).
- Docker Engine/Desktop running, with Docker Compose.
- Available local ports 5432 and 8000, or override them in `.env` for Docker.

## Local Development: Database in Docker, API on Machine

From the repository root, enter the backend directory first:

```sh
cd backend
```

Run all commands below from `backend/`:

```sh
uv sync --locked
uv run python scripts/init_env.py
docker compose up -d --wait db
uv run alembic upgrade head
uv run uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```

- Swagger UI: http://127.0.0.1:8000/docs
- Liveness: http://127.0.0.1:8000/api/v1/health/live
- Database readiness: http://127.0.0.1:8000/api/v1/health/ready

## Run Entire Stack in Docker

After creating `.env`, run:

```sh
docker compose --profile full up -d --build --wait
docker compose --profile full ps -a
docker compose logs -f api
```

Stop stack:

```sh
docker compose --profile full down
```

## Checks and Tests

```sh
uv run ruff check .
uv run ruff format --check .
uv run pytest -m "not integration"
```

