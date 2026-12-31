/**
 * Centralized specific-product and category image resolver for ARPPB Customer module.
 * Priority for product images:
 * 1. Valid seller-uploaded image URL (ignoring stale category fallbacks & mismatched legacy assets)
 * 2. Specific product-name keyword matching (longest/most-specific first, word-boundary safe,
 *    case-insensitive, plural/typo/extra-space tolerant)
 * 3. Same-crop variety matching (never uses sourceRawMaterial or another crop's category photo)
 * 4. Neutral non-crop placeholder SVG data URI (never shows another crop's image as fallback)
 */

const NEUTRAL_PLACEHOLDER_SVG = `
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400" width="400" height="400">
  <defs>
    <linearGradient id="bg" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#F8FAFC"/>
      <stop offset="100%" stop-color="#ECFDF5"/>
    </linearGradient>
  </defs>
  <rect width="400" height="400" fill="url(#bg)"/>
  <circle cx="200" cy="190" r="64" fill="#CCFBF1" opacity="0.65"/>
  <path d="M162 192h76v42a8 8 0 0 1-8 8h-60a8 8 0 0 1-8-8v-42z" fill="none" stroke="#0F766E" stroke-width="5" stroke-linejoin="round"/>
  <path d="M156 192l12-26h64l12 26" fill="none" stroke="#0F766E" stroke-width="5" stroke-linejoin="round"/>
  <path d="M200 166v76" stroke="#0F766E" stroke-width="4" opacity="0.45"/>
  <text x="200" y="280" font-family="Inter, Segoe UI, Arial, sans-serif" font-size="18" font-weight="600" text-anchor="middle" fill="#0F766E" opacity="0.75">Image Unavailable</text>
</svg>`.trim();

export const NEUTRAL_PRODUCT_PLACEHOLDER = `data:image/svg+xml;charset=UTF-8,${encodeURIComponent(
  NEUTRAL_PLACEHOLDER_SVG
)}`;

// Legacy mismatched asset paths mapped to their verified replacements (original assets preserved on disk)
const LEGACY_IMAGE_REPLACEMENTS = {
  '/assets/product-images/groundnut-oil.jpg': '/assets/product-images/groundnut-oil.webp',
  '/assets/product-images/groundnut-oil-2.jpg': '/assets/product-images/groundnut-oil.webp',
  '/assets/product-images/groundnut-oil-3.jpg': '/assets/product-images/groundnut-oil.webp',
};

// Ordered strictly from most-specific (processed/compound names) to general commodity names
// so e.g. "Turmeric Powder" never matches "Turmeric", and "Groundnut Oil" never matches "Groundnut".
const SPECIFIC_PRODUCT_IMAGE_RULES = [
  // By-products
  {
    keywords: ['paddy straw', 'rice bran', 'paddy husk', 'rice husk', 'straw', 'husk', 'bran'],
    image: '/assets/product-images/paddy-straw-husk.jpg',
  },
  // Specific processed powders, flours & oils
  {
    keywords: ['turmeric powder', 'turmeric powders', 'termeric powder', 'turmaric powder', 'haldi powder'],
    image: '/assets/product-images/turmeric-powder.jpg',
  },
  {
    keywords: [
      'red chilli powder',
      'red chili powder',
      'chilli powder',
      'chili powder',
      'chilly powder',
      'chilli powders',
      'mirchi powder',
    ],
    image: '/assets/product-images/red-chilli-powder.jpg',
  },
  {
    keywords: ['wheat flour', 'whole wheat flour', 'chakki atta', 'atta'],
    image: '/assets/product-images/wheat-flour.jpg',
  },
  {
    keywords: ['maize flour', 'corn flour', 'cornmeal', 'corn meal', 'makka flour'],
    image: '/assets/product-images/maize-flour.jpg',
  },
  {
    keywords: ['groundnut oil', 'groundnut oils', 'ground nut oil', 'ground nut oils', 'peanut oil', 'peanut oils'],
    image: '/assets/product-images/groundnut-oil.webp',
  },
  {
    keywords: ['cotton lint bale', 'cotton lint bales', 'cotton bale', 'cotton bales', 'lint bale', 'lint bales', 'cotton lint'],
    image: '/assets/product-images/cotton-lint-bales.webp',
  },
  {
    keywords: ['cotton seed', 'cotton seeds', 'cottonseed', 'cottonseeds'],
    image: '/assets/product-images/cotton-seed.jpg',
  },
  {
    keywords: ['maize kernel', 'maize kernels', 'corn kernel', 'corn kernels'],
    image: '/assets/product-images/yellow-maize-kernels.jpg',
  },
  // Distinct unprocessed Paddy vs milled Sona Masoori Rice vs generic Rice
  {
    keywords: [
      'sona masoori paddy',
      'sona masuri paddy',
      'raw paddy',
      'unprocessed paddy',
      'bpt 5204 paddy',
      'paddy',
      'dhan',
    ],
    image: '/assets/product-images/paddy.jpg',
  },
  {
    keywords: [
      'sona masoori white rice',
      'sona masuri white rice',
      'sona masoori rice',
      'sona masuri rice',
      'sona masoori',
      'sona masuri',
    ],
    image: '/assets/product-images/sona-masoori-rice.webp',
  },
  {
    keywords: [
      'white rice',
      'brown rice',
      'basmati rice',
      'premium rice',
      'boiled rice',
      'raw rice',
      'steamed rice',
      'milled rice',
      'rice',
    ],
    image: '/assets/product-images/rice.jpg',
  },
  {
    keywords: ['bpt 5204'],
    image: '/assets/product-images/paddy.jpg',
  },
  // Whole commodities, fruits & vegetables
  {
    keywords: ['cucumber', 'cucumbers', 'cucmber', 'cucumbur', 'kheera', 'khira', 'dosakaya'],
    image: '/assets/product-images/cucumber.webp',
  },
  {
    keywords: ['banana', 'bananas', 'kela'],
    image: '/assets/product-images/banana.jpg',
  },
  {
    keywords: ['beetroot', 'beetroots', 'beet root', 'beet roots', 'chukandar'],
    image: '/assets/product-images/beetroot.jpg',
  },
  {
    keywords: ['cabbage', 'cabbages', 'cabage', 'cabages', 'patta gobhi', 'band gobhi'],
    image: '/assets/product-images/cabbage.jpg',
  },
  {
    keywords: ['turmeric', 'turmerics', 'termeric', 'termerics', 'turmaric', 'haldi', 'duggirala'],
    image: '/assets/product-images/turmeric.jpg',
  },
  {
    keywords: ['teja chilli', 'teja chillies', 'teja chili', 'teja chilis', 'teja red chilli', 'teja red chili', 'teja s17', 'teja premium'],
    image: '/assets/product-images/teja-chilli.webp',
  },
  {
    keywords: [
      'red chilli',
      'red chillies',
      'red chili',
      'red chilis',
      'chilli',
      'chillies',
      'chillis',
      'chili',
      'chilis',
      'chilly',
      'mirchi',
      'mirch',
      'teja',
    ],
    image: '/assets/product-images/red-chillies.jpg',
  },
  {
    keywords: ['wheat', 'wheats', 'sharbati', 'gehun'],
    image: '/assets/product-images/wheat.jpg',
  },
  {
    keywords: ['yellow maize', 'maize', 'maizes', 'corn', 'corns', 'makka', 'bhutta'],
    image: '/assets/product-images/yellow-maize-kernels.jpg',
  },
  {
    keywords: ['cotton', 'cottons', 'kapas', 'bt cotton'],
    image: '/assets/product-images/cotton.jpg',
  },
  {
    keywords: ['coriander', 'corianders', 'corriander', 'corrianders', 'dhania'],
    image: '/assets/product-images/coriander-seeds.jpg',
  },
  {
    keywords: ['groundnut', 'groundnuts', 'ground nut', 'ground nuts', 'peanut', 'peanuts', 'moongphali'],
    image: '/assets/product-images/groundnut.jpg',
  },
  {
    keywords: ['soybean', 'soybeans', 'soya bean', 'soya beans', 'soya'],
    image: '/assets/product-images/soybean.jpg',
  },
  {
    keywords: ['mustard', 'mustards', 'sarson'],
    image: '/assets/product-images/mustard-seeds.jpg',
  },
  {
    keywords: ['sunflower', 'sunflowers', 'surajmukhi'],
    image: '/assets/product-images/sunflower-seeds.jpg',
  },
  {
    keywords: ['sugarcane', 'sugar cane', 'ganna'],
    image: '/assets/product-images/sugarcane.jpg',
  },
  {
    keywords: ['bengal gram', 'bengal grams', 'chana', 'chickpea', 'chickpeas'],
    image: '/assets/product-images/bengal-gram.jpg',
  },
  {
    keywords: ['green moong', 'moong', 'mung', 'green gram', 'green grams'],
    image: '/assets/product-images/green-moong.jpg',
  },
  {
    keywords: ['red gram', 'red grams', 'toor', 'arhar', 'pigeon pea', 'pigeon peas'],
    image: '/assets/product-images/whole-red-gram.jpg',
  },
  {
    keywords: ['coconut', 'coconuts', 'copra', 'nariyal'],
    image: '/assets/product-images/coconut-copra.jpg',
  },
  {
    keywords: ['tomato', 'tomatoes', 'tomatos', 'tamatar'],
    image: '/assets/product-images/tomato.jpg',
  },
  {
    keywords: ['onion', 'onions', 'pyaz', 'kanda'],
    image: '/assets/product-images/onion.jpg',
  },
  {
    keywords: ['potato', 'potatoes', 'potatos', 'aloo', 'alu'],
    image: '/assets/product-images/potato.jpg',
  },
  {
    keywords: ['apple', 'apples', 'seb', 'shimla apple'],
    image: '/assets/product-images/apple.jpg',
  },
];

const CATEGORY_IMAGE_RULES = [
  {
    keywords: ['food grain', 'food grains', 'cereal', 'cereals', 'grain', 'grains', 'millet', 'millets'],
    image: '/assets/category-images/food-grains.jpg',
  },
  {
    keywords: ['pulse', 'pulses', 'dal', 'lentil', 'lentils', 'gram', 'beans'],
    image: '/assets/category-images/pulses.jpg',
  },
  {
    keywords: ['oil seed', 'oil seeds', 'oilseed', 'oilseeds', 'oil'],
    image: '/assets/category-images/oil-seeds.jpg',
  },
  {
    keywords: ['spice', 'spices', 'condiment', 'condiments', 'masala'],
    image: '/assets/category-images/spices.jpg',
  },
  {
    keywords: ['commercial', 'fiber', 'fibre', 'cash crop'],
    image: '/assets/category-images/commercial-crops.jpg',
  },
  {
    keywords: ['other raw', 'other', 'by-product', 'byproduct', 'processed', 'vegetable', 'vegetables', 'horticulture'],
    image: '/assets/category-images/other-raw-materials.jpg',
  },
];

function normalizeText(value = '') {
  return String(value || '')
    .toLowerCase()
    .replace(/[_-]+/g, ' ')
    .replace(/[^a-z0-9\s]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function matchesKeyword(normalizedText, keyword) {
  if (!normalizedText || !keyword) return false;
  const escaped = keyword.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const pattern = new RegExp(`(?:^|\\s)${escaped}(?:\\s|$)`);
  return pattern.test(normalizedText);
}

function findMatchingRule(normalizedText, rules) {
  if (!normalizedText) return null;
  for (const rule of rules) {
    if (rule.keywords.some((kw) => matchesKeyword(normalizedText, kw))) {
      return rule.image;
    }
  }
  return null;
}

export function isValidImageUrl(url) {
  if (typeof url !== 'string') return false;
  const trimmed = url.trim();
  if (!trimmed) return false;
  const lower = trimmed.toLowerCase();
  if (lower === 'null' || lower === 'undefined' || lower === 'none' || lower === 'n/a') {
    return false;
  }
  return (
    lower.startsWith('http://') ||
    lower.startsWith('https://') ||
    lower.startsWith('/') ||
    lower.startsWith('data:image/')
  );
}

function sanitizeProductImageUrl(url) {
  if (!isValidImageUrl(url)) return null;
  const trimmed = url.trim();
  const lower = trimmed.toLowerCase();
  // Never treat category fallback images as product-specific photos
  if (lower.startsWith('/assets/category-images/')) {
    return null;
  }
  return LEGACY_IMAGE_REPLACEMENTS[lower] || trimmed;
}

import { getMappedCategoryImage } from './categoryImageMap';

export function resolveCategoryImage(category = '') {
  const mapped = getMappedCategoryImage(category);
  if (mapped) return mapped;
  const norm = normalizeText(category);
  return findMatchingRule(norm, CATEGORY_IMAGE_RULES) || NEUTRAL_PRODUCT_PLACEHOLDER;
}

export function resolveProductImage(productOrName = '') {
  const isObj = productOrName && typeof productOrName === 'object';

  if (isObj) {
    const sellerImage =
      sanitizeProductImageUrl(productOrName.imageUrl) ||
      sanitizeProductImageUrl(productOrName.productImage) ||
      sanitizeProductImageUrl(productOrName.image);
    if (sellerImage) {
      return sellerImage;
    }
  }

  const primaryNameText = isObj
    ? normalizeText(
        productOrName.rawProductName ||
          productOrName.productName ||
          productOrName.cropName ||
          productOrName.name ||
          ''
      )
    : normalizeText(productOrName);

  // When both product name and crop variety are available, ensure explicit unprocessed
  // paddy form cues in variety take precedence unless product name explicitly states rice.
  if (isObj) {
    const varietyText = normalizeText(productOrName.cropVariety || productOrName.variety || '');
    const explicitlyMilledRice =
      matchesKeyword(primaryNameText, 'rice') ||
      matchesKeyword(primaryNameText, 'bran') ||
      matchesKeyword(primaryNameText, 'husk') ||
      matchesKeyword(primaryNameText, 'straw');
    const varietyIsRawPaddy =
      matchesKeyword(varietyText, 'paddy') ||
      matchesKeyword(varietyText, 'raw paddy') ||
      matchesKeyword(varietyText, 'dhan');
    if (varietyIsRawPaddy && !explicitlyMilledRice) {
      return '/assets/product-images/paddy.jpg';
    }
  }

  const primaryMatch = findMatchingRule(primaryNameText, SPECIFIC_PRODUCT_IMAGE_RULES);
  if (primaryMatch) {
    return primaryMatch;
  }

  if (isObj) {
    // Also check display name separately when rawProductName was set
    const altNameText = normalizeText(productOrName.productName || productOrName.name || '');
    if (altNameText && altNameText !== primaryNameText) {
      const altMatch = findMatchingRule(altNameText, SPECIFIC_PRODUCT_IMAGE_RULES);
      if (altMatch) {
        return altMatch;
      }
    }

    // Variety fallback only (same crop); never fall back to sourceRawMaterial or another crop's category photo
    const varietyText = normalizeText(productOrName.cropVariety || productOrName.variety || '');
    const varietyMatch = findMatchingRule(varietyText, SPECIFIC_PRODUCT_IMAGE_RULES);
    if (varietyMatch) {
      return varietyMatch;
    }
  }

  return NEUTRAL_PRODUCT_PLACEHOLDER;
}

export function resolveProductImages(productOrName = '') {
  const primary = resolveProductImage(productOrName);
  if (primary.startsWith('/assets/product-images/') && primary.endsWith('.jpg')) {
    const base = primary.slice(0, -4);
    return [primary, `${base}-2.jpg`, `${base}-3.jpg`];
  }
  return [primary, primary, primary];
}
