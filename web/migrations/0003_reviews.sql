-- Beside Reviews & Feedback Table
-- Migration 0003: Store user feedback, ratings, and vetted website testimonials

CREATE TABLE IF NOT EXISTS reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rating INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
    sentiment TEXT NOT NULL CHECK (sentiment IN ('positive', 'neutral', 'negative')),
    review_text TEXT,
    author_name TEXT,
    platform TEXT NOT NULL CHECK (platform IN ('windows', 'android', 'other')),
    app_version TEXT NOT NULL,
    allow_website_display INTEGER NOT NULL DEFAULT 1 CHECK (allow_website_display IN (0, 1)),
    is_approved INTEGER NOT NULL DEFAULT 0 CHECK (is_approved IN (0, 1)),
    created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_reviews_approved
    ON reviews(is_approved, allow_website_display, created_at DESC);
