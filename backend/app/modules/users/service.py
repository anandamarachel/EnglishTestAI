from sqlalchemy.ext.asyncio import AsyncSession

from app.modules.users.models import User
from app.modules.users.schemas import ClassRef, UpdateProfileRequest, UserOut


def class_ref(user: User) -> ClassRef | None:
    if user.class_id is None:
        return None
    return ClassRef(class_id=user.class_id, name=user.class_name, grade=user.class_grade)


def to_user_out(user: User) -> UserOut:
    return UserOut(
        user_id=user.user_id,
        email=user.email,
        display_name=user.display_name,
        user_role=user.user_role,
        school_class=class_ref(user),
        created_at=user.created_at,
    )


async def update_profile(db: AsyncSession, user: User, data: UpdateProfileRequest) -> User:
    # Only the display name is mutable; role and email are not accepted by the schema.
    user.display_name = data.display_name
    await db.commit()
    await db.refresh(user)
    return user
