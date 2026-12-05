"""Manage the school's classes from the server (there is no admin screen for this).

    python -m app.modules.school.cli list
    python -m app.modules.school.cli add X-A --grade 10 [--homeroom "Ibu Sari"]
    python -m app.modules.school.cli update X-A [--name X-1] [--grade 10] [--homeroom "..."]
    python -m app.modules.school.cli delete X-A        (only when no student is in it)

Docker: make prod-classes ARGS="add X-A --grade 10"
"""

import argparse
import asyncio
import sys

from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.core.config import Settings
from app.db import models  # noqa: F401 -- register all tables for the users foreign key
from app.modules.school.models import GRADES, SchoolClass
from app.modules.users.models import User


class CliError(Exception):
    pass


def _name(value: str) -> str:
    value = value.strip()
    if not value or len(value) > 20:
        raise argparse.ArgumentTypeError("use 1-20 characters, e.g. X-A")
    return value


def _homeroom(value: str) -> str | None:
    value = value.strip()
    if len(value) > 100:
        raise argparse.ArgumentTypeError("use at most 100 characters")
    return value or None  # --homeroom "" clears it


def parser() -> argparse.ArgumentParser:
    root = argparse.ArgumentParser(prog="classes", description="Manage school classes.")
    commands = root.add_subparsers(dest="command", required=True)
    commands.add_parser("list", help="show classes and how many students each has")
    add = commands.add_parser("add", help="create a class")
    add.add_argument("name", type=_name)
    add.add_argument("--grade", type=int, choices=GRADES, required=True)
    add.add_argument("--homeroom", type=_homeroom)
    update = commands.add_parser("update", help="rename a class or change its grade/homeroom")
    update.add_argument("name", type=_name)
    update.add_argument("--name", dest="new_name", type=_name)
    update.add_argument("--grade", type=int, choices=GRADES)
    update.add_argument("--homeroom", type=_homeroom, default=...)
    delete = commands.add_parser("delete", help="delete an empty class")
    delete.add_argument("name", type=_name)
    return root


async def _get(db: AsyncSession, name: str) -> SchoolClass:
    found = await db.scalar(select(SchoolClass).where(SchoolClass.name == name))
    if found is None:
        raise CliError(f"No class named {name!r}.")
    return found


async def run(db: AsyncSession, args: argparse.Namespace) -> str:
    if args.command == "list":
        rows = (
            await db.execute(
                select(SchoolClass, func.count(User.user_id))
                .outerjoin(User, User.class_id == SchoolClass.class_id)
                .group_by(SchoolClass.class_id)
                .order_by(SchoolClass.grade, SchoolClass.name)
            )
        ).all()
        if not rows:
            return "No classes yet. Add one: add X-A --grade 10"
        return "\n".join(
            f"{c.name:<8} grade {c.grade}  {count:>3} students  {c.homeroom or ''}".rstrip()
            for c, count in rows
        )
    if args.command == "add":
        db.add(SchoolClass(name=args.name, grade=args.grade, homeroom=args.homeroom))
        await _commit(db, args.name)
        return f"Added {args.name} (grade {args.grade})."
    school_class = await _get(db, args.name)
    if args.command == "update":
        if args.new_name is not None:
            school_class.name = args.new_name
        if args.grade is not None:
            school_class.grade = args.grade
        if args.homeroom is not ...:
            school_class.homeroom = args.homeroom
        await _commit(db, args.new_name or args.name)
        return f"Updated {school_class.name}."
    members = await db.scalar(
        select(func.count()).select_from(User).where(User.class_id == school_class.class_id)
    )
    if members:
        raise CliError(f"{args.name} still has {members} students; move them first.")
    await db.delete(school_class)
    await db.commit()
    return f"Deleted {args.name}."


async def _commit(db: AsyncSession, name: str) -> None:
    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        raise CliError(f"A class named {name!r} already exists.") from None


async def main(argv: list[str]) -> int:
    args = parser().parse_args(argv)
    engine = create_async_engine(Settings().database_url, hide_parameters=True)
    try:
        async with async_sessionmaker(engine, expire_on_commit=False)() as db:
            print(await run(db, args))
    except CliError as error:
        print(error, file=sys.stderr)
        return 1
    finally:
        await engine.dispose()
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main(sys.argv[1:])))
