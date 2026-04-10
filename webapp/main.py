from fastapi import FastAPI, Request, Depends, Query
from fastapi.templating import Jinja2Templates
from fastapi.staticfiles import StaticFiles
from fastapi.responses import JSONResponse
from sqlalchemy.orm import Session
from sqlalchemy import text, func, desc
from typing import Optional
import math

from database import get_db
from models import Source, Article, BiasAnalysis

app = FastAPI(title="PoliNews")
app.mount("/static", StaticFiles(directory="static"), name="static")
templates = Jinja2Templates(directory="templates")


def bias_label_pl(score) -> str:
    if score is None:
        return "nieznany"
    s = float(score)
    if s <= -3.5:  return "skrajna lewica"
    if s <= -2.0:  return "lewica"
    if s <= -0.5:  return "centrolewica"
    if s <= 0.5:   return "centrum"
    if s <= 2.0:   return "centroprawica"
    if s <= 3.5:   return "prawica"
    return "skrajna prawica"


def bias_color(score) -> str:
    if score is None:
        return "#888888"
    s = float(score)
    if s <= -3.5:  return "#c0392b"
    if s <= -2.0:  return "#e74c3c"
    if s <= -0.5:  return "#e67e22"
    if s <= 0.5:   return "#95a5a6"
    if s <= 2.0:   return "#3498db"
    if s <= 3.5:   return "#2980b9"
    return "#1a5276"


# Dodaj helpery do szablonów
templates.env.globals["bias_label_pl"] = bias_label_pl
templates.env.globals["bias_color"] = bias_color


# ============================================================
# Strony HTML
# ============================================================

@app.get("/")
async def index(
    request: Request,
    db: Session = Depends(get_db),
    page: int = Query(1, ge=1),
    bias_min: float = Query(-5.0),
    bias_max: float = Query(5.0),
    sentiment: Optional[str] = Query(None),
    source_id: Optional[int] = Query(None),
    technique: Optional[str] = Query(None),
):
    limit = 20
    offset = (page - 1) * limit

    # Zapytanie bazowe
    q = db.query(Article, Source, BiasAnalysis)\
        .join(Source, Article.source_id == Source.id)\
        .outerjoin(BiasAnalysis, Article.id == BiasAnalysis.article_id)\
        .filter(Source.is_active == True)

    # Filtrowanie po source_id
    if source_id:
        q = q.filter(Article.source_id == source_id)

    # Filtrowanie po bias artykułu (jeśli przeanalizowany) lub bias źródła
    q = q.filter(
        func.coalesce(BiasAnalysis.political_score, Source.political_bias).between(bias_min, bias_max)
    )

    # Filtrowanie po sentymencie
    if sentiment:
        q = q.filter(BiasAnalysis.sentiment == sentiment)

    # Filtrowanie po technice manipulacji
    if technique:
        q = q.filter(BiasAnalysis.detected_techniques.contains([technique]))

    total = q.count()
    rows = q.order_by(desc(Article.published_at)).offset(offset).limit(limit).all()

    articles_data = []
    for article, source, analysis in rows:
        articles_data.append({
            "article": article,
            "source": source,
            "analysis": analysis,
        })

    sources = db.query(Source).filter(Source.is_active == True).order_by(Source.political_bias).all()

    return templates.TemplateResponse("index.html", {
        "request": request,
        "articles": articles_data,
        "sources": sources,
        "page": page,
        "total_pages": math.ceil(total / limit),
        "total": total,
        "filters": {
            "bias_min": bias_min,
            "bias_max": bias_max,
            "sentiment": sentiment,
            "source_id": source_id,
            "technique": technique,
        },
    })


@app.get("/article/{article_id}")
async def article_detail(request: Request, article_id: int, db: Session = Depends(get_db)):
    row = db.query(Article, Source, BiasAnalysis)\
        .join(Source, Article.source_id == Source.id)\
        .outerjoin(BiasAnalysis, Article.id == BiasAnalysis.article_id)\
        .filter(Article.id == article_id)\
        .first()

    if not row:
        return templates.TemplateResponse("404.html", {"request": request}, status_code=404)

    article, source, analysis = row
    return templates.TemplateResponse("article.html", {
        "request": request,
        "article": article,
        "source": source,
        "analysis": analysis,
    })


@app.get("/sources")
async def sources_page(request: Request, db: Session = Depends(get_db)):
    rows = db.query(
        Source,
        func.count(Article.id).label("article_count"),
        func.count(BiasAnalysis.id).label("analyzed_count"),
        func.avg(BiasAnalysis.emotional_score).label("avg_emotional"),
        func.avg(BiasAnalysis.manipulation_score).label("avg_manipulation"),
    )\
        .outerjoin(Article, Source.id == Article.source_id)\
        .outerjoin(BiasAnalysis, Article.id == BiasAnalysis.article_id)\
        .filter(Source.is_active == True)\
        .group_by(Source.id)\
        .order_by(Source.political_bias)\
        .all()

    return templates.TemplateResponse("sources.html", {
        "request": request,
        "sources": rows,
    })


# ============================================================
# API JSON
# ============================================================

@app.get("/api/articles")
async def api_articles(
    db: Session = Depends(get_db),
    page: int = Query(1, ge=1),
    limit: int = Query(20, le=100),
    bias_min: float = Query(-5.0),
    bias_max: float = Query(5.0),
):
    offset = (page - 1) * limit
    q = db.query(Article, Source, BiasAnalysis)\
        .join(Source)\
        .outerjoin(BiasAnalysis, Article.id == BiasAnalysis.article_id)\
        .filter(Source.is_active == True)\
        .filter(func.coalesce(BiasAnalysis.political_score, Source.political_bias).between(bias_min, bias_max))\
        .order_by(desc(Article.published_at))

    total = q.count()
    rows = q.offset(offset).limit(limit).all()

    results = []
    for article, source, analysis in rows:
        results.append({
            "id": article.id,
            "title": article.title,
            "url": article.url,
            "published_at": article.published_at.isoformat() if article.published_at else None,
            "source": {"id": source.id, "name": source.name, "bias": float(source.political_bias)},
            "analysis": {
                "political_score": float(analysis.political_score) if analysis and analysis.political_score else None,
                "emotional_score": float(analysis.emotional_score) if analysis and analysis.emotional_score else None,
                "manipulation_score": float(analysis.manipulation_score) if analysis and analysis.manipulation_score else None,
                "sentiment": analysis.sentiment if analysis else None,
                "detected_techniques": analysis.detected_techniques if analysis else [],
            } if analysis else None,
        })

    return {"total": total, "page": page, "results": results}


@app.get("/api/stats")
async def api_stats(db: Session = Depends(get_db)):
    total_articles = db.query(func.count(Article.id)).scalar()
    analyzed = db.query(func.count(Article.id)).filter(Article.is_analyzed == True).scalar()
    sources_count = db.query(func.count(Source.id)).filter(Source.is_active == True).scalar()

    return {
        "total_articles": total_articles,
        "analyzed_articles": analyzed,
        "pending_analysis": total_articles - analyzed,
        "sources_count": sources_count,
    }
