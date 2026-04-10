-- ============================================================
-- PoliNews - Schemat bazy danych
-- ============================================================

-- Tabela źródeł RSS
CREATE TABLE IF NOT EXISTS sources (
    id              SERIAL PRIMARY KEY,
    name            VARCHAR(100) NOT NULL,
    url             VARCHAR(500) NOT NULL,
    rss_url         VARCHAR(500) NOT NULL UNIQUE,
    political_bias  DECIMAL(3,1) NOT NULL CHECK (political_bias BETWEEN -5 AND 5),
    bias_label      VARCHAR(20)  NOT NULL,
    color_hex       VARCHAR(7)   NOT NULL DEFAULT '#888888',
    is_active       BOOLEAN DEFAULT TRUE,
    created_at      TIMESTAMP DEFAULT NOW()
);

-- Tabela artykułów
CREATE TABLE IF NOT EXISTS articles (
    id              SERIAL PRIMARY KEY,
    source_id       INTEGER NOT NULL REFERENCES sources(id),
    title           TEXT NOT NULL,
    description     TEXT,
    url             VARCHAR(1000) NOT NULL,
    published_at    TIMESTAMP,
    fetched_at      TIMESTAMP DEFAULT NOW(),
    guid            VARCHAR(1000),
    author          VARCHAR(200),
    image_url       VARCHAR(1000),
    is_analyzed     BOOLEAN DEFAULT FALSE,
    UNIQUE(url)
);

-- Tabela wyników analizy bias
CREATE TABLE IF NOT EXISTS bias_analysis (
    id                  SERIAL PRIMARY KEY,
    article_id          INTEGER NOT NULL REFERENCES articles(id) UNIQUE,
    political_score     DECIMAL(4,2) CHECK (political_score BETWEEN -5 AND 5),
    emotional_score     DECIMAL(3,2) CHECK (emotional_score BETWEEN 0 AND 1),
    manipulation_score  DECIMAL(3,2) CHECK (manipulation_score BETWEEN 0 AND 1),
    objectivity_score   DECIMAL(3,2) CHECK (objectivity_score BETWEEN 0 AND 1),
    detected_techniques JSONB DEFAULT '[]',
    emotional_words     JSONB DEFAULT '[]',
    sentiment           VARCHAR(20),
    ai_explanation      TEXT,
    tokens_used         INTEGER,
    analyzed_at         TIMESTAMP DEFAULT NOW()
);

-- Indeksy
CREATE INDEX IF NOT EXISTS idx_articles_source_id   ON articles(source_id);
CREATE INDEX IF NOT EXISTS idx_articles_published_at ON articles(published_at DESC);
CREATE INDEX IF NOT EXISTS idx_articles_is_analyzed  ON articles(is_analyzed);
CREATE INDEX IF NOT EXISTS idx_articles_fetched_at   ON articles(fetched_at DESC);

-- Widok łączący artykuły z analizą
CREATE OR REPLACE VIEW articles_with_bias AS
SELECT
    a.id,
    a.title,
    a.description,
    a.url,
    a.published_at,
    a.fetched_at,
    a.image_url,
    a.author,
    a.is_analyzed,
    s.id            AS source_id,
    s.name          AS source_name,
    s.url           AS source_url,
    s.political_bias AS source_bias,
    s.bias_label    AS source_bias_label,
    s.color_hex     AS source_color,
    ba.political_score,
    ba.emotional_score,
    ba.manipulation_score,
    ba.objectivity_score,
    ba.detected_techniques,
    ba.emotional_words,
    ba.sentiment,
    ba.ai_explanation
FROM articles a
JOIN sources s ON a.source_id = s.id
LEFT JOIN bias_analysis ba ON a.id = ba.article_id;

-- ============================================================
-- Dane źródeł RSS (polskie media)
-- ============================================================
INSERT INTO sources (name, url, rss_url, political_bias, bias_label, color_hex) VALUES
-- Skrajna lewica
('OKO.press',           'https://oko.press',                    'https://oko.press/feed/',                          -4.0, 'far-left',      '#c0392b'),
('Krytyka Polityczna',  'https://krytykapolityczna.pl',         'https://krytykapolityczna.pl/feed/',               -4.0, 'far-left',      '#c0392b'),
-- Lewica
('Gazeta Wyborcza',     'https://wyborcza.pl',                  'https://wyborcza.pl/rss/wyborcza.xml',            -3.0, 'left',          '#e74c3c'),
-- Centrolewica
('TVN24',               'https://tvn24.pl',                     'https://tvn24.pl/najnowsze.xml',                  -2.0, 'center-left',   '#e67e22'),
('Newsweek Polska',     'https://www.newsweek.pl',              'https://www.newsweek.pl/rss.xml',                 -2.0, 'center-left',   '#e67e22'),
-- Centrum
('Onet',                'https://www.onet.pl',                  'https://wiadomosci.onet.pl/.feed',                -0.5, 'center',        '#95a5a6'),
('PAP',                 'https://www.pap.pl',                   'https://www.pap.pl/rss.xml',                       0.0, 'center',        '#95a5a6'),
('Rzeczpospolita',      'https://www.rp.pl',                    'https://www.rp.pl/rss/1019307',                    0.5, 'center',        '#95a5a6'),
-- Centroprawica
('Wirtualna Polska',    'https://wiadomosci.wp.pl',             'https://wiadomosci.wp.pl/rss.xml',                 1.5, 'center-right',  '#3498db'),
('Wprost',              'https://www.wprost.pl',                'https://www.wprost.pl/rss',                        2.0, 'center-right',  '#3498db'),
-- Prawica
('wPolityce.pl',        'https://wpolityce.pl',                 'https://wpolityce.pl/rss.xml',                     3.5, 'right',         '#2980b9'),
('Do Rzeczy',           'https://dorzeczy.pl',                  'https://dorzeczy.pl/rss.xml',                      4.0, 'right',         '#2980b9'),
-- Skrajna prawica
('Niezależna.pl',       'https://niezalezna.pl',                'https://niezalezna.pl/feed/',                      4.5, 'far-right',     '#1a5276'),
('Fronda',              'https://www.fronda.pl',                'https://www.fronda.pl/rss',                        5.0, 'far-right',     '#1a5276')
ON CONFLICT (rss_url) DO NOTHING;
