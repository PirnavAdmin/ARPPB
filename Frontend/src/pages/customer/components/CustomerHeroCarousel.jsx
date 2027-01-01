import { useState, useEffect, useRef, useCallback } from 'react';
import { ArrowRight } from 'lucide-react';
import styles from './CustomerHeroCarousel.module.css';

const SLIDES = [
  {
    id: 'vegetables',
    heading: 'Farm Fresh Vegetables',
    description: 'Discover fresh vegetables directly from farms.',
    image: '/images/banners/vegetables-banner.jpg',
    alt: 'Fresh tomatoes, carrots, capsicum, and cucumbers in a wooden basket',
    category: 'Horticulture',
  },
  {
    id: 'fruits',
    heading: 'Naturally Fresh Fruits',
    description: 'Explore seasonal fruits from trusted growers.',
    image: '/images/banners/fruits-banner.jpg',
    alt: 'Fresh apples, mangoes, grapes, and oranges in a fruit orchard',
    category: 'Horticulture',
  },
  {
    id: 'grains',
    heading: 'Quality Grains & Cereals',
    description: 'Find rice, wheat and essential grains in one place.',
    image: '/images/banners/grains-banner.jpg',
    alt: 'Golden wheat fields, rice sacks, and harvested grains',
    category: 'Cereals',
  },
  {
    id: 'oilseeds',
    heading: 'Premium Oilseeds',
    description: 'Explore sunflower, sesame and groundnut varieties.',
    image: '/images/banners/oilseeds-banner.jpg',
    alt: 'Sunflower fields, sesame seeds, and groundnuts',
    category: 'Oilseeds',
  },
];

function formatCustomerName(rawName) {
  const cleaned = String(rawName || '').trim();
  if (!cleaned) return 'Customer';
  return cleaned
    .split(/\s+/)
    .map((w) => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase())
    .join(' ');
}

export default function CustomerHeroCarousel({
  customerName,
  onBrowseCategory,
  searchBar,
}) {
  const [activeIndex, setActiveIndex] = useState(0);
  const touchStartX = useRef(null);

  const nextSlide = useCallback(() => {
    setActiveIndex((prev) => (prev + 1) % SLIDES.length);
  }, []);

  const prevSlide = useCallback(() => {
    setActiveIndex((prev) => (prev - 1 + SLIDES.length) % SLIDES.length);
  }, []);

  // Preload next banner image
  useEffect(() => {
    const nextIdx = (activeIndex + 1) % SLIDES.length;
    const img = new Image();
    img.src = SLIDES[nextIdx].image;
  }, [activeIndex]);

  // Continuous 5000ms autoplay; restarts whenever activeIndex changes (e.g. dot click)
  useEffect(() => {
    const timer = setInterval(nextSlide, 5000);
    return () => clearInterval(timer);
  }, [activeIndex, nextSlide]);

  const handleTouchStart = (e) => {
    touchStartX.current = e.touches?.[0]?.clientX ?? null;
  };

  const handleTouchEnd = (e) => {
    if (touchStartX.current === null) return;
    const endX = e.changedTouches?.[0]?.clientX ?? touchStartX.current;
    const diff = touchStartX.current - endX;
    if (Math.abs(diff) > 40) {
      if (diff > 0) nextSlide();
      else prevSlide();
    }
    touchStartX.current = null;
  };

  const currentSlide = SLIDES[activeIndex];
  const displayName = formatCustomerName(customerName);

  return (
    <section
      className={styles.carouselWrapper}
      aria-label="Featured Agricultural Categories"
      onTouchStart={handleTouchStart}
      onTouchEnd={handleTouchEnd}
    >
      <div className={styles.heroStage}>
        {/* Background Sliding Images */}
        <div className={styles.slidesViewport} aria-hidden="true">
          <div
            className={styles.slidesTrack}
            style={{ transform: `translate3d(-${activeIndex * 100}%, 0, 0)` }}
          >
            {SLIDES.map((slide, idx) => (
              <div
                key={slide.id}
                className={`${styles.slideItem} ${idx === activeIndex ? styles.slideActive : ''}`}
              >
                <img
                  src={slide.image}
                  alt={slide.alt}
                  className={styles.slideImage}
                  loading={idx === 0 ? 'eager' : 'lazy'}
                />
              </div>
            ))}
          </div>
          <div className={styles.gradientOverlay} />
        </div>

        {/* Left Content: Stationary Welcome + Category Promo */}
        <div className={styles.contentRow}>
          <div className={styles.textBlock}>
            <p className={styles.welcomeText}>Welcome, {displayName}!</p>
            <div key={currentSlide.id} className={styles.promoBlock}>
              <h1 className={styles.heading}>{currentSlide.heading}</h1>
              <p className={styles.description}>{currentSlide.description}</p>
              <button
                type="button"
                onClick={() => onBrowseCategory?.(currentSlide.category)}
                className={styles.ctaButton}
              >
                <span>Browse Products</span>
                <ArrowRight className="w-4 h-4" />
              </button>
            </div>
          </div>
        </div>

        {/* Carousel Pagination Dots Only */}
        <div className={styles.controlsBar}>
          <div className={styles.dots} role="tablist" aria-label="Banner slides">
            {SLIDES.map((slide, idx) => (
              <button
                key={slide.id}
                type="button"
                role="tab"
                aria-selected={idx === activeIndex}
                aria-label={`Show ${slide.heading}`}
                onClick={() => setActiveIndex(idx)}
                className={`${styles.dot} ${idx === activeIndex ? styles.dotActive : ''}`}
              />
            ))}
          </div>
        </div>

        {/* Stationary Search Bar */}
        {searchBar && <div className={styles.searchBarContainer}>{searchBar}</div>}
      </div>
    </section>
  );
}
