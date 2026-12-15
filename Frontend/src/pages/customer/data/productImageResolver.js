/**
 * Reusable specific-product and category fallback image resolver for ARPPB Customer Marketplace.
 * Priority:
 * 1. Seller-uploaded original image URL (when valid and non-empty)
 * 2. Specific product-name keyword matching (ordered most-specific / longest-phrase first, word-boundary safe)
 * 3. Variety / raw-material fallback matching (when product name had no specific match)
 * 4. Broad category image match
 * 5. Common agricultural placeholder
 */

export const NEUTRAL_PRODUCT_PLACEHOLDER = '/assets/category-images/other-raw-materials.jpg';

// Ordered strictly from most-specific (processed/compound names) to general commodity names
// so e.g. "Turmeric Powder" never matches "Turmeric", and "Red Chilli Powder" never matches "Red Chilli".
const SPECIFIC_PRODUCT_IMAGE_RULES = [
  // By-products
  {
    keywords: ['paddy straw', 'rice bran', 'paddy husk', 'rice husk', 'straw', 'husk', 'bran'],
    image: '/assets/product-images/paddy-straw-husk.jpg',
  },
  // Specific processed powders & flours
  {
    keywords: ['turmeric powder', 'haldi powder'],
    image: '/assets/product-images/turmeric-powder.jpg',
  },
  {
    keywords: ['red chilli powder', 'red chili powder', 'chilli powder', 'chili powder', 'chilly powder', 'mirchi powder'],
    image: '/assets/product-images/red-chilli-powder.jpg',
  },
  {
    keywords: ['wheat flour', 'whole wheat flour', 'chakki atta', 'atta'],
    image: '/assets/product-images/wheat-flour.jpg',
  },
  {
    keywords: ['maize flour', 'corn flour', 'cornmeal', 'makka flour'],
    image: '/assets/product-images/maize-flour.jpg',
  },
  {
    keywords: ['groundnut oil', 'peanut oil', 'ground nut oil'],
    image: '/assets/product-images/groundnut-oil.jpg',
  },
  {
    keywords: ['cotton seed', 'cotton seeds', 'cottonseed', 'cottonseeds'],
    image: '/assets/product-images/cotton-seed.jpg',
  },
  {
    keywords: ['maize kernel', 'maize kernels', 'corn kernel', 'corn kernels'],
    image: '/assets/product-images/yellow-maize-kernels.jpg',
  },
  // Distinct Rice vs Paddy
  {
    keywords: [
      'white rice',
      'brown rice',
      'basmati rice',
      'sona masoori rice',
      'sona masuri rice',
      'premium rice',
      'boiled rice',
      'raw rice',
      'steamed rice',
      'rice',
    ],
    image: '/assets/product-images/rice.jpg',
  },
  {
    keywords: ['paddy', 'sona masoori', 'sona masuri', 'bpt 5204', 'dhan'],
    image: '/assets/product-images/paddy.jpg',
  },
  // Whole commodities & vegetables
  {
    keywords: ['banana', 'bananas', 'kela'],
    image: '/assets/product-images/banana.jpg',
  },
  {
    keywords: ['beetroot', 'beetroots', 'beet root', 'chukandar'],
    image: '/assets/product-images/beetroot.jpg',
  },
  {
    keywords: ['cabbage', 'cabbages', 'cabage', 'patta gobhi', 'band gobhi'],
    image: '/assets/product-images/cabbage.jpg',
  },
  {
    keywords: ['turmeric', 'turmerics', 'termeric', 'haldi', 'duggirala'],
    image: '/assets/product-images/turmeric.jpg',
  },
  {
    keywords: ['red chilli', 'red chillies', 'red chili', 'red chilis', 'chilli', 'chillies', 'chili', 'chilis', 'chilly', 'mirchi', 'mirch', 'teja'],
    image: '/assets/product-images/red-chillies.jpg',
  },
  {
    keywords: ['wheat', 'wheats', 'sharbati', 'gehun'],
    image: '/assets/product-images/wheat.jpg',
  },
  {
    keywords: ['yellow maize', 'maize', 'corn', 'makka', 'bhutta'],
    image: '/assets/product-images/yellow-maize-kernels.jpg',
  },
  {
    keywords: ['cotton', 'kapas', 'bt cotton'],
    image: '/assets/product-images/cotton.jpg',
  },
  {
    keywords: ['coriander', 'corianders', 'dhania'],
    image: '/assets/product-images/coriander-seeds.jpg',
  },
  {
    keywords: ['groundnut', 'groundnuts', 'peanut', 'peanuts', 'moongphali'],
    image: '/assets/product-images/groundnut.jpg',
  },
  {
    keywords: ['soybean', 'soybeans', 'soya bean', 'soya'],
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
    keywords: ['bengal gram', 'chana', 'chickpea', 'chickpeas'],
    image: '/assets/product-images/bengal-gram.jpg',
  },
  {
    keywords: ['green moong', 'moong', 'mung', 'green gram'],
    image: '/assets/product-images/green-moong.jpg',
  },
  {
    keywords: ['red gram', 'toor', 'arhar', 'pigeon pea', 'pigeon peas'],
    image: '/assets/product-images/whole-red-gram.jpg',
  },
  {
    keywords: ['coconut', 'coconuts', 'copra', 'nariyal'],
    image: '/assets/product-images/coconut-copra.jpg',
  },
  {
    keywords: ['tomato', 'tomatoes', 'tamatar'],
    image: '/assets/product-images/tomato.jpg',
  },
  {
    keywords: ['onion', 'onions', 'pyaz', 'kanda'],
    image: '/assets/product-images/onion.jpg',
  },
  {
    keywords: ['potato', 'potatoes', 'aloo', 'alu'],
    image: '/assets/product-images/potato.jpg',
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

export function resolveCategoryImage(category = '') {
  const norm = normalizeText(category);
  return findMatchingRule(norm, CATEGORY_IMAGE_RULES) || NEUTRAL_PRODUCT_PLACEHOLDER;
}

export function resolveProductImage(productOrName = '', maybeCategory = '') {
  const isObj = productOrName && typeof productOrName === 'object';

  if (isObj) {
    const sellerImage = productOrName.imageUrl || productOrName.image;
    if (isValidImageUrl(sellerImage)) {
      return sellerImage.trim();
    }
  }

  const primaryNameText = isObj
    ? normalizeText(productOrName.productName || productOrName.name || '')
    : normalizeText(productOrName);

  const primaryMatch = findMatchingRule(primaryNameText, SPECIFIC_PRODUCT_IMAGE_RULES);
  if (primaryMatch) {
    return primaryMatch;
  }

  if (isObj) {
    const secondaryText = normalizeText(
      `${productOrName.cropVariety || ''} ${productOrName.sourceRawMaterial || ''}`
    );
    const secondaryMatch = findMatchingRule(secondaryText, SPECIFIC_PRODUCT_IMAGE_RULES);
    if (secondaryMatch) {
      return secondaryMatch;
    }
  }

  const categoryText = isObj
    ? normalizeText(productOrName.category || productOrName.cropCategory || '')
    : normalizeText(maybeCategory);

  if (categoryText) {
    return resolveCategoryImage(categoryText);
  }

  return NEUTRAL_PRODUCT_PLACEHOLDER;
}

export function resolveProductImages(productOrName = '', maybeCategory = '') {
  const primary = resolveProductImage(productOrName, maybeCategory);
  if (primary.startsWith('/assets/product-images/') && primary.endsWith('.jpg')) {
    const base = primary.slice(0, -4);
    return [primary, `${base}-2.jpg`, `${base}-3.jpg`];
  }
  return [primary, primary, primary];
}
