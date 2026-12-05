from typing import Annotated

from fastapi import Depends

from app.core.errors import ApiError
from app.modules.auth.dependencies import CurrentUserDep
from app.modules.auth.service import CurrentUser


async def get_admin(current: CurrentUserDep) -> CurrentUser:
    """Admins only. Students and teachers get 403 (they are logged in, just not allowed)."""
    if current.user.user_role != "admin":
        raise ApiError(403, "FORBIDDEN", "Admin access only.")
    return current


AdminDep = Annotated[CurrentUser, Depends(get_admin)]
