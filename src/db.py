"""Database connection shared by all notebooks."""
import sqlalchemy as sa

# Project database. No password here: psycopg2 reads it from ~/.pgpass,
# so no credentials end up in the public repo.
DB_URL = "postgresql+psycopg2://kkbox_loader@localhost:5432/kkbox_retention"


def get_engine() -> sa.Engine:
    """Return an engine for kkbox_retention. It connects only when the first query runs."""
    return sa.create_engine(DB_URL)
