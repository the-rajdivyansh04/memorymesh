from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from app.config import settings
from app.db import database_ok

app = FastAPI(title="MemoryMesh", version="0.1.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origin_list,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/health")
def health() -> JSONResponse:
    db_up = database_ok()
    body = {
        "status": "ok" if db_up else "degraded",
        "db": "ok" if db_up else "down",
        "extraction_mode": settings.extraction_mode,
    }
    return JSONResponse(status_code=200 if db_up else 503, content=body)
