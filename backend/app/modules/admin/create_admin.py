"""Create a web admin account, or set a new password for one. The only way to get the admin
role: registration never offers it.

    python -m app.modules.admin.create_admin --email admin@school.sch.id --name "Admin Sekolah"
    python -m app.modules.admin.create_admin --email admin@school.sch.id --reset-password

The password is asked twice at the prompt (never as an argument, so it stays out of shell
history). Docker: make prod-create-admin EMAIL=... NAME="..."
"""

import argparse
import asyncio
import getpass
import sys

from pydantic import TypeAdapter, ValidationError
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.core.config import Settings
from app.core.security import PasswordService
from app.db import models  # noqa: F401 -- register all tables
from app.modules.auth.models import AuthSession
from app.modules.auth.schemas import Email
from app.modules.users.models import User
from app.modules.users.schemas import DisplayName


class CliError(Exception):
    pass


def read_password(settings: Settings) -> str:
    password = getpass.getpass("New admin password: ")
    if not settings.password_min_length <= len(password) <= settings.password_max_length:
        raise CliError(f"Use at least {settings.password_min_length} characters.")
    if getpass.getpass("Repeat the password: ") != password:
        raise CliError("Passwords do not match.")
    return password


async def create_or_reset(
    settings: Settings, email: str, name: str | None, reset: bool, password: str
) -> str:
    engine = create_async_engine(settings.database_url, hide_parameters=True)
    try:
        async with async_sessionmaker(engine, expire_on_commit=False)() as db:
            user = await db.scalar(select(User).where(User.email == email).with_for_update())
            password_hash = await PasswordService(settings).hash(password)
            if reset:
                if user is None or user.user_role != "admin":
                    raise CliError(f"No admin account for {email}.")
                user.password_hash = password_hash
                user.password_changed_at = func.now()
                user.is_active = True
                # Log out every device that used the old password.
                await db.execute(
                    update(AuthSession)
                    .where(AuthSession.user_id == user.user_id, AuthSession.revoked_at.is_(None))
                    .values(revoked_at=func.now())
                )
                await db.commit()
                return f"New password set for {email}; existing sessions were logged out."
            if user is not None:
                raise CliError(
                    f"{email} already has an account ({user.user_role}). Use another email,"
                    " or --reset-password for an existing admin."
                )
            db.add(
                User(email=email, display_name=name, password_hash=password_hash, user_role="admin")
            )
            await db.commit()
            return f"Admin account created for {email}. Log in to the web admin with it."
    finally:
        await engine.dispose()


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="create_admin", description=__doc__.split("\n\n")[0])
    parser.add_argument("--email", required=True)
    parser.add_argument("--name", help="Display name, e.g. 'Admin Sekolah' (new accounts)")
    parser.add_argument("--reset-password", action="store_true", help="for an existing admin")
    args = parser.parse_args(argv)
    try:
        email = TypeAdapter(Email).validate_python(args.email)
        name = None
        if not args.reset_password:
            if args.name is None:
                raise CliError("--name is required for a new admin.")
            name = TypeAdapter(DisplayName).validate_python(args.name)
    except ValidationError as error:
        print(f"Invalid value: {error.errors()[0]['msg']}", file=sys.stderr)
        return 1
    except CliError as error:
        print(error, file=sys.stderr)
        return 1
    settings = Settings()
    try:
        password = read_password(settings)
        print(asyncio.run(create_or_reset(settings, email, name, args.reset_password, password)))
    except CliError as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
