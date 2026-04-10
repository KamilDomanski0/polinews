from sqlalchemy import Column, Integer, String, Text, Boolean, Numeric, DateTime, ForeignKey
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import relationship
from sqlalchemy.sql import func
from database import Base


class Source(Base):
    __tablename__ = "sources"

    id             = Column(Integer, primary_key=True)
    name           = Column(String(100), nullable=False)
    url            = Column(String(500), nullable=False)
    rss_url        = Column(String(500), nullable=False, unique=True)
    political_bias = Column(Numeric(3, 1), nullable=False)
    bias_label     = Column(String(20), nullable=False)
    color_hex      = Column(String(7), default="#888888")
    is_active      = Column(Boolean, default=True)
    created_at     = Column(DateTime, server_default=func.now())

    articles = relationship("Article", back_populates="source")


class Article(Base):
    __tablename__ = "articles"

    id           = Column(Integer, primary_key=True)
    source_id    = Column(Integer, ForeignKey("sources.id"), nullable=False)
    title        = Column(Text, nullable=False)
    description  = Column(Text)
    url          = Column(String(1000), nullable=False, unique=True)
    published_at = Column(DateTime)
    fetched_at   = Column(DateTime, server_default=func.now())
    guid         = Column(String(1000))
    author       = Column(String(200))
    image_url    = Column(String(1000))
    is_analyzed  = Column(Boolean, default=False)

    source   = relationship("Source", back_populates="articles")
    analysis = relationship("BiasAnalysis", back_populates="article", uselist=False)


class BiasAnalysis(Base):
    __tablename__ = "bias_analysis"

    id                  = Column(Integer, primary_key=True)
    article_id          = Column(Integer, ForeignKey("articles.id"), nullable=False, unique=True)
    political_score     = Column(Numeric(4, 2))
    emotional_score     = Column(Numeric(3, 2))
    manipulation_score  = Column(Numeric(3, 2))
    objectivity_score   = Column(Numeric(3, 2))
    detected_techniques = Column(JSONB, default=list)
    emotional_words     = Column(JSONB, default=list)
    sentiment           = Column(String(20))
    ai_explanation      = Column(Text)
    tokens_used         = Column(Integer)
    analyzed_at         = Column(DateTime, server_default=func.now())

    article = relationship("Article", back_populates="analysis")
