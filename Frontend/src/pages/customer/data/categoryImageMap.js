export const CATEGORY_IMAGE_MAP = {
  'agricultural produce': '/images/categories/agricultural-produce.webp',
  cereals: '/images/categories/cereals.webp',
  commercial: '/images/categories/commercial.webp',
  'food grains and cereals': '/images/categories/food-grains-and-cereals.webp',
  horticulture: '/images/categories/horticulture.webp',
  oilseeds: '/images/categories/oilseeds.webp',
  'other products': '/images/categories/other-products.webp',
  'processed foods': '/images/categories/processed-foods.webp',
};

export function normalizeCategoryKey(value = '') {
  return String(value || '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

export function getMappedCategoryImage(categoryName = '') {
  const key = normalizeCategoryKey(categoryName);
  return key ? CATEGORY_IMAGE_MAP[key] || null : null;
}

export default getMappedCategoryImage;
