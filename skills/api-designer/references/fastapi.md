# FastAPI (Python)

Load with the shared rules in `agent.md`. Pydantic v2; Python 3.13–3.15.

### Endpoint Structure
```python
from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, status

router = APIRouter(prefix="/orders", tags=["Orders"])

@router.get("/", response_model=PaginatedResponse[OrderResponse])
async def list_orders(
    db: Annotated[AsyncSession, Depends(get_db)],
    caller: Annotated[User, Depends(get_current_user)],
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
    cursor: str | None = None,
) -> PaginatedResponse[OrderResponse]:
    # Tenant scope comes from the authenticated caller, never from a query parameter.
    return await order_service.list_for_tenant(db, caller.tenant_id, limit, cursor)

@router.get("/{order_id}", response_model=OrderResponse)
async def get_order(
    order_id: UUID,
    db: Annotated[AsyncSession, Depends(get_db)],
    caller: Annotated[User, Depends(get_current_user)],
) -> OrderResponse:
    order = await order_service.get_for_tenant(db, order_id, caller.tenant_id)
    if order is None:
        # Same response for "missing" and "belongs to another tenant" prevents ID enumeration.
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND)
    return order
```

### Pydantic Schemas
```python
from pydantic import BaseModel, ConfigDict, EmailStr, Field

class UserCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")   # reject unknown fields (API3, mass assignment)
    email: EmailStr
    name: str = Field(min_length=2, max_length=100)
    # NIST SP 800-63B-4: at least 15 characters when the password is the only factor,
    # at least 8 when it is one factor of MFA. Allow at least 64. No composition rules;
    # check candidates against a breached-password list instead.
    password: str = Field(min_length=15, max_length=128)

class UserUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str | None = Field(None, min_length=2, max_length=100)
    # No role, tenant_id, or is_admin here: privileged fields get their own admin route.

class UserResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    email: EmailStr
    name: str
    created_at: datetime
    # Output schema lists only fields the caller may see; never return the ORM object directly.
```

## Upload size limit

Read at most the limit plus one byte and reject oversized inputs before storing anything:

```python
limit = 10 * 1024 * 1024
contents = await file.read(limit + 1)
if len(contents) > limit:
    raise HTTPException(413, "File too large")
```

## Problem Details handlers

FastAPI's default handlers don't emit this format. Register shared handlers:

```python
from fastapi import Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

import logging
import uuid

logger = logging.getLogger(__name__)

@app.middleware("http")
async def assign_request_id(request: Request, call_next):
    request.state.request_id = f"req_{uuid.uuid4().hex}"   # before routing, so every handler has it
    response = await call_next(request)
    response.headers["X-Request-ID"] = request.state.request_id
    return response

TITLES = {400: "Malformed request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
          405: "Method Not Allowed", 409: "Conflict", 412: "Precondition Failed",
          413: "Payload Too Large", 422: "Request validation failed", 429: "Too Many Requests"}

def problem(status: int, request: Request, headers=None, **extra) -> JSONResponse:
    request_id = getattr(request.state, "request_id", None)
    body = {"type": "about:blank", "status": status, "instance": request.url.path, "request_id": request_id,
            "title": TITLES.get(status, "Internal Server Error" if status >= 500 else "Request failed"), **extra}
    # Set X-Request-ID here too: unhandled 500s are rendered outside the user middleware
    out_headers = {**(headers or {}), **({"X-Request-ID": request_id} if request_id else {})}
    return JSONResponse(body, status_code=status, media_type="application/problem+json", headers=out_headers)

@app.exception_handler(StarletteHTTPException)
async def http_problem(request: Request, exc: StarletteHTTPException):
    # Stable public title from the status; exc.detail may hold internal text.
    # Forward protocol headers such as WWW-Authenticate, Allow, and Retry-After.
    return problem(exc.status_code, request, headers=exc.headers)

@app.exception_handler(RequestValidationError)
async def validation_problem(request: Request, exc: RequestValidationError):
    # FastAPI's own body decoder reports type "json_invalid" with msg "JSON decode error".
    # A pydantic Json field (including an element of a top-level list) uses the same type with a
    # different message, and stays a 422.
    if any(e.get("type") == "json_invalid" and e.get("msg") == "JSON decode error" for e in exc.errors()):
        return problem(400, request)
    # Field path and error type code only. Messages can carry custom-validator text or the
    # rejected input (it may be a password), so they stay out of the response.
    def pointer(loc) -> str:   # RFC 6901: escape "~" then "/"; "" is the whole document
        return "".join("/" + str(p).replace("~", "~0").replace("/", "~1") for p in loc[1:])
    errors = [{"pointer": pointer(e["loc"]), "code": e["type"]} for e in exc.errors()]
    return problem(422, request, errors=errors)

@app.exception_handler(Exception)
async def unhandled_problem(request: Request, exc: Exception):
    # Error class and request id only; the traceback goes to the access-controlled error tracker
    logger.error("unhandled request failure request_id=%s error=%s",
                 getattr(request.state, "request_id", None), type(exc).__name__)
    return problem(500, request)
```

Starlette re-raises the original exception after sending this response, and Uvicorn logs it with the full traceback on the `uvicorn.error` logger. Route that logger to the same access-controlled sink as the error tracker, or add a redacting filter, in the logging config. Verify with a test exception carrying a sensitive marker that the marker doesn't reach ordinary logs.

The FastAPI message text is an implementation detail. Pin the FastAPI version, and keep the malformed-JSON test so an upgrade that changes it fails loudly.

Test each of these for `Content-Type`, body, and headers:
- an unknown route (404);
- a challenged 401 that keeps `WWW-Authenticate`;
- a 429 that keeps `Retry-After`;
- malformed JSON (400);
- a well-formed body with an invalid `Json` field such as `{"options": "invalid"}` (422);
- a top-level list body whose `Json` element is invalid (422, not 400);
- an unhandled exception (500 Problem Details with no traceback, and `X-Request-ID` set). Use `ASGITransport(app=app, raise_app_exceptions=False)` so the test sees the real 500 response;
- an `HTTPException` whose `detail` holds a sensitive marker, and a custom validator message: neither text appears in the response;
- a well-formed invalid body (422) that doesn't echo a rejected password.

## Tests

Use `httpx.AsyncClient` with `ASGITransport` (see test-engineer). Cover an allowed request, a denied role, a cross-tenant ID (404), and the error cases above.
