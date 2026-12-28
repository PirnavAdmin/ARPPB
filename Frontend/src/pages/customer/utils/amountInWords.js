/**
 * Converts a numeric INR amount into Indian English words (Crores, Lakhs, Thousands, Rupees, Paise).
 * Example: 5000.01 -> "Five Thousand Rupees and One Paisa Only."
 */

const ONES = [
  '',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
  'Eleven',
  'Twelve',
  'Thirteen',
  'Fourteen',
  'Fifteen',
  'Sixteen',
  'Seventeen',
  'Eighteen',
  'Nineteen',
];

const TENS = [
  '',
  '',
  'Twenty',
  'Thirty',
  'Forty',
  'Fifty',
  'Sixty',
  'Seventy',
  'Eighty',
  'Ninety',
];

function twoDigitsToWords(n) {
  if (n === 0) return '';
  if (n < 20) return ONES[n];
  const ten = Math.floor(n / 10);
  const rem = n % 10;
  return rem ? `${TENS[ten]} ${ONES[rem]}` : TENS[ten];
}

function threeDigitsToWords(n) {
  if (n === 0) return '';
  const hundred = Math.floor(n / 100);
  const rem = n % 100;
  if (hundred && rem) return `${ONES[hundred]} Hundred ${twoDigitsToWords(rem)}`;
  if (hundred) return `${ONES[hundred]} Hundred`;
  return twoDigitsToWords(rem);
}

function integerToIndianWords(num) {
  if (num === 0) return 'Zero';
  let remaining = num;
  const parts = [];

  const crore = Math.floor(remaining / 10000000);
  if (crore > 0) {
    parts.push(`${integerToIndianWords(crore)} Crore`);
    remaining %= 10000000;
  }

  const lakh = Math.floor(remaining / 100000);
  if (lakh > 0) {
    parts.push(`${twoDigitsToWords(lakh)} Lakh`);
    remaining %= 100000;
  }

  const thousand = Math.floor(remaining / 1000);
  if (thousand > 0) {
    parts.push(`${twoDigitsToWords(thousand)} Thousand`);
    remaining %= 1000;
  }

  if (remaining > 0) {
    parts.push(threeDigitsToWords(remaining));
  }

  return parts.join(' ').trim();
}

export function amountToIndianWords(amount) {
  const numeric = Number(amount);
  if (!Number.isFinite(numeric) || numeric < 0) {
    return 'Zero Rupees Only.';
  }

  const totalPaise = Math.round((numeric + Number.EPSILON) * 100);
  const rupees = Math.floor(totalPaise / 100);
  const paise = totalPaise % 100;

  if (rupees === 0 && paise === 0) {
    return 'Zero Rupees Only.';
  }

  const segments = [];
  if (rupees > 0) {
    segments.push(`${integerToIndianWords(rupees)} ${rupees === 1 ? 'Rupee' : 'Rupees'}`);
  }
  if (paise > 0) {
    segments.push(`${twoDigitsToWords(paise)} ${paise === 1 ? 'Paisa' : 'Paise'}`);
  }

  return `${segments.join(' and ')} Only.`;
}

export default amountToIndianWords;
