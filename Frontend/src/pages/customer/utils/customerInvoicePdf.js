/**
 * Centralized high-quality PDF export and pure-JS ZIP packager for Customer invoices.
 * - Uses smart DOM block / table-row pagination on A4 portrait (#FBFAF1 cream canvas)
 *   so summary boxes never split across pages and table headers repeat on overflow pages.
 * - Renders via html-to-image to preserve crisp ₹ (U+20B9) glyphs and product thumbnails.
 * - Stamps "Original for Recipient" and "Page X of Y" on every page.
 * - Includes a zero-dependency stored ZIP builder for "Download All Invoices".
 */

import { toPng } from 'html-to-image';
import { jsPDF } from 'jspdf';

const A4_WIDTH_MM = 210;
const A4_HEIGHT_MM = 297;
const PAGE_MARGIN_X_MM = 6.5;
const PAGE_TOP_MM = 6.5;
const PAGE_FOOTER_RESERVE_MM = 11;
const CONTENT_WIDTH_MM = A4_WIDTH_MM - PAGE_MARGIN_X_MM * 2;
const MAX_Y_MM = A4_HEIGHT_MM - PAGE_FOOTER_RESERVE_MM;
const CREAM_BG_RGB = [251, 250, 241]; // #FBFAF1
const DARK_GREEN_RGB = [9, 76, 61]; // #094C3D
const SECONDARY_RGB = [51, 65, 85]; // #334155

function fillCreamPage(pdf) {
  pdf.setFillColor(...CREAM_BG_RGB);
  pdf.rect(0, 0, A4_WIDTH_MM, A4_HEIGHT_MM, 'F');
}

function drawFooterOnAllPages(pdf) {
  const totalPages = pdf.getNumberOfPages();
  for (let i = 1; i <= totalPages; i += 1) {
    pdf.setPage(i);
    pdf.setDrawColor(227, 235, 214); // #E3EBD6
    pdf.setLineWidth(0.3);
    pdf.line(PAGE_MARGIN_X_MM, A4_HEIGHT_MM - 9.5, A4_WIDTH_MM - PAGE_MARGIN_X_MM, A4_HEIGHT_MM - 9.5);

    pdf.setFont('helvetica', 'normal');
    pdf.setFontSize(8.2);
    pdf.setTextColor(...SECONDARY_RGB);
    pdf.text('Thank you for shopping with ARPPB Agricultural Marketplace.', PAGE_MARGIN_X_MM, A4_HEIGHT_MM - 4.8);

    pdf.setFont('helvetica', 'bold');
    pdf.setTextColor(...DARK_GREEN_RGB);
    const rightText =
      totalPages > 1 ? `Original for Recipient  |  Page ${i} of ${totalPages}` : 'Original for Recipient';
    pdf.text(rightText, A4_WIDTH_MM - PAGE_MARGIN_X_MM, A4_HEIGHT_MM - 4.8, { align: 'right' });
  }
}

async function captureElementAsMm(el, pixelRatio = 3, explicitBg = null) {
  const rect = el.getBoundingClientRect();
  if (!rect.width || !rect.height) return null;
  const blockBg =
    explicitBg ||
    el.getAttribute('data-pdf-bg') ||
    (el.getAttribute('data-pdf-block') === 'header' ? '#094C3D' : '#FBFAF1');
  const dataUrl = await toPng(el, {
    pixelRatio,
    backgroundColor: blockBg,
    cacheBust: true,
    skipFonts: false,
  });
  const heightMm = (rect.height * CONTENT_WIDTH_MM) / rect.width;
  return { dataUrl, heightMm };
}

/**
 * Generates an A4 portrait PDF from a structured invoice root element.
 * Supports multi-page overflow with repeating table headers and non-splitting blocks.
 *
 * @param {HTMLElement} element - The invoice root container (`#arppb-invoice-body`)
 * @param {string} filename - Output PDF filename
 * @param {object} options
 * @param {boolean} options.save - If true, triggers browser download; if false, returns Uint8Array
 */
export async function exportInvoiceElementToPdf(
  element,
  filename = 'ARPPB_Invoice.pdf',
  { save = true } = {}
) {
  if (!element) throw new Error('Invoice element not found for PDF export.');

  // Wait briefly for any product thumbnail images to finish decoding
  const imgs = Array.from(element.querySelectorAll('img'));
  await Promise.all(
    imgs.map((img) => {
      if (img.complete) return Promise.resolve();
      return new Promise((resolve) => {
        const done = () => resolve();
        img.addEventListener('load', done, { once: true });
        img.addEventListener('error', done, { once: true });
        setTimeout(done, 2500);
      });
    })
  );

  const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4', compress: true });
  const rootWidth = element.getBoundingClientRect().width || 800;
  const blocks = Array.from(element.querySelectorAll('[data-pdf-block]'));

  // Fallback if element has no section markers: capture whole element cleanly
  if (blocks.length === 0) {
    fillCreamPage(pdf);
    const fullDataUrl = await toPng(element, {
      pixelRatio: 2,
      backgroundColor: '#FBFAF1',
      cacheBust: true,
    });
    const rect = element.getBoundingClientRect();
    const imgHeight = rect.width > 0 ? (rect.height * CONTENT_WIDTH_MM) / rect.width : MAX_Y_MM - PAGE_TOP_MM;
    let remaining = imgHeight;
    let offset = PAGE_TOP_MM;
    pdf.addImage(fullDataUrl, 'PNG', PAGE_MARGIN_X_MM, offset, CONTENT_WIDTH_MM, imgHeight, undefined, 'FAST');
    remaining -= MAX_Y_MM - PAGE_TOP_MM;
    while (remaining > 0) {
      pdf.addPage();
      fillCreamPage(pdf);
      offset = PAGE_TOP_MM - (imgHeight - remaining);
      pdf.addImage(fullDataUrl, 'PNG', PAGE_MARGIN_X_MM, offset, CONTENT_WIDTH_MM, imgHeight, undefined, 'FAST');
      remaining -= MAX_Y_MM - PAGE_TOP_MM;
    }
    drawFooterOnAllPages(pdf);
    if (save) {
      pdf.save(filename);
      return null;
    }
    return new Uint8Array(pdf.output('arraybuffer'));
  }

  fillCreamPage(pdf);
  let cursorY = PAGE_TOP_MM;
  const sectionGapMm = 2.2;
  const tableHeaderCache = new Map();

  for (const block of blocks) {
    const blockType = block.getAttribute('data-pdf-block');

    if (blockType === 'table') {
      const tableKey = block.getAttribute('data-pdf-table-key') || 'table';
      const theadEl = block.querySelector('[data-pdf-thead]');
      const rowEls = Array.from(block.querySelectorAll('[data-pdf-row]'));
      const emptyEl = block.querySelector('[data-pdf-empty]');

      let headerShot = tableHeaderCache.get(tableKey);
      if (!headerShot && theadEl) {
        headerShot = await captureElementAsMm(theadEl, 2);
        if (headerShot) tableHeaderCache.set(tableKey, headerShot);
      }

      // Add section title if present inside the table card
      const titleEl = block.querySelector('[data-pdf-table-title]');
      if (titleEl) {
        const titleShot = await captureElementAsMm(titleEl, 2);
        if (titleShot) {
          const minNeeded = titleShot.heightMm + (headerShot?.heightMm || 0) + 10;
          if (cursorY > PAGE_TOP_MM && cursorY + minNeeded > MAX_Y_MM) {
            pdf.addPage();
            fillCreamPage(pdf);
            cursorY = PAGE_TOP_MM;
          }
          pdf.addImage(
            titleShot.dataUrl,
            'PNG',
            PAGE_MARGIN_X_MM,
            cursorY,
            CONTENT_WIDTH_MM,
            titleShot.heightMm,
            undefined,
            'FAST'
          );
          cursorY += titleShot.heightMm;
        }
      }

      if (headerShot) {
        if (cursorY > PAGE_TOP_MM && cursorY + headerShot.heightMm + 8 > MAX_Y_MM) {
          pdf.addPage();
          fillCreamPage(pdf);
          cursorY = PAGE_TOP_MM;
        }
        pdf.addImage(
          headerShot.dataUrl,
          'PNG',
          PAGE_MARGIN_X_MM,
          cursorY,
          CONTENT_WIDTH_MM,
          headerShot.heightMm,
          undefined,
          'FAST'
        );
        cursorY += headerShot.heightMm;
      }

      if (rowEls.length > 0) {
        for (const rowEl of rowEls) {
          const rowShot = await captureElementAsMm(rowEl, 2);
          if (!rowShot) continue;
          if (cursorY > PAGE_TOP_MM && cursorY + rowShot.heightMm > MAX_Y_MM) {
            pdf.addPage();
            fillCreamPage(pdf);
            cursorY = PAGE_TOP_MM;
            if (headerShot) {
              pdf.addImage(
                headerShot.dataUrl,
                'PNG',
                PAGE_MARGIN_X_MM,
                cursorY,
                CONTENT_WIDTH_MM,
                headerShot.heightMm,
                undefined,
                'FAST'
              );
              cursorY += headerShot.heightMm;
            }
          }
          pdf.addImage(
            rowShot.dataUrl,
            'PNG',
            PAGE_MARGIN_X_MM,
            cursorY,
            CONTENT_WIDTH_MM,
            rowShot.heightMm,
            undefined,
            'FAST'
          );
          cursorY += rowShot.heightMm;
        }
      } else if (emptyEl) {
        const emptyShot = await captureElementAsMm(emptyEl, 2);
        if (emptyShot) {
          if (cursorY > PAGE_TOP_MM && cursorY + emptyShot.heightMm > MAX_Y_MM) {
            pdf.addPage();
            fillCreamPage(pdf);
            cursorY = PAGE_TOP_MM;
          }
          pdf.addImage(
            emptyShot.dataUrl,
            'PNG',
            PAGE_MARGIN_X_MM,
            cursorY,
            CONTENT_WIDTH_MM,
            emptyShot.heightMm,
            undefined,
            'FAST'
          );
          cursorY += emptyShot.heightMm;
        }
      }

      cursorY += sectionGapMm;
      continue;
    }

    const rect = block.getBoundingClientRect();
    if (!rect.width || !rect.height) continue;
    const estHeightMm = (rect.height * CONTENT_WIDTH_MM) / rootWidth;
    if (cursorY > PAGE_TOP_MM && cursorY + estHeightMm > MAX_Y_MM) {
      pdf.addPage();
      fillCreamPage(pdf);
      cursorY = PAGE_TOP_MM;
    }

    const shot = await captureElementAsMm(block, 3);
    if (!shot) continue;

    // Header sits flush top; subsequent blocks keep clean breathing room
    const drawY = cursorY;
    pdf.addImage(
      shot.dataUrl,
      'PNG',
      PAGE_MARGIN_X_MM,
      drawY,
      CONTENT_WIDTH_MM,
      shot.heightMm,
      undefined,
      'FAST'
    );
    cursorY += shot.heightMm + sectionGapMm;
  }

  drawFooterOnAllPages(pdf);

  if (save) {
    pdf.save(filename);
    return null;
  }
  return new Uint8Array(pdf.output('arraybuffer'));
}

// --- Zero-dependency CRC32 & Stored ZIP Builder for Bulk Invoice Downloads ---
const CRC32_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i += 1) {
    let c = i;
    for (let j = 0; j < 8; j += 1) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    table[i] = c >>> 0;
  }
  return table;
})();

function crc32(bytes) {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i += 1) {
    c = CRC32_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function getDosDateTime(date = new Date()) {
  const year = Math.max(1980, date.getFullYear());
  const dosDate = ((year - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
  const dosTime = (date.getHours() << 11) | (date.getMinutes() << 5) | Math.floor(date.getSeconds() / 2);
  return { dosDate, dosTime };
}

/**
 * Packages multiple `{ filename: string, data: Uint8Array }` entries into a standard `.zip` Blob.
 */
export function buildZipBlob(entries = []) {
  const encoder = new TextEncoder();
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  const { dosDate, dosTime } = getDosDateTime();

  for (const entry of entries) {
    const nameBytes = encoder.encode(entry.filename);
    const data = entry.data instanceof Uint8Array ? entry.data : new Uint8Array(entry.data);
    const crc = crc32(data);

    // Local file header (30 bytes + filename)
    const lh = new Uint8Array(30 + nameBytes.length);
    const lv = new DataView(lh.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true); // version needed
    lv.setUint16(6, 0x0800, true); // UTF-8 filename
    lv.setUint16(8, 0, true); // method 0 = store
    lv.setUint16(10, dosTime, true);
    lv.setUint16(12, dosDate, true);
    lv.setUint32(14, crc, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, data.length, true);
    lv.setUint16(26, nameBytes.length, true);
    lv.setUint16(28, 0, true);
    lh.set(nameBytes, 30);

    localParts.push(lh, data);

    // Central directory header (46 bytes + filename)
    const ch = new Uint8Array(46 + nameBytes.length);
    const cv = new DataView(ch.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(4, 20, true);
    cv.setUint16(6, 20, true);
    cv.setUint16(8, 0x0800, true);
    cv.setUint16(10, 0, true);
    cv.setUint16(12, dosTime, true);
    cv.setUint16(14, dosDate, true);
    cv.setUint32(16, crc, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, data.length, true);
    cv.setUint16(28, nameBytes.length, true);
    cv.setUint16(30, 0, true);
    cv.setUint16(32, 0, true);
    cv.setUint16(34, 0, true);
    cv.setUint16(36, 0, true);
    cv.setUint32(38, 0, true);
    cv.setUint32(42, offset, true);
    ch.set(nameBytes, 46);

    centralParts.push(ch);
    offset += lh.length + data.length;
  }

  const centralSize = centralParts.reduce((s, p) => s + p.length, 0);
  const eocd = new Uint8Array(22);
  const ev = new DataView(eocd.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(4, 0, true);
  ev.setUint16(6, 0, true);
  ev.setUint16(8, entries.length, true);
  ev.setUint16(10, entries.length, true);
  ev.setUint32(12, centralSize, true);
  ev.setUint32(16, offset, true);
  ev.setUint16(20, 0, true);

  return new Blob([...localParts, ...centralParts, eocd], { type: 'application/zip' });
}

export function triggerBlobDownload(blob, filename) {
  const url = window.URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.URL.revokeObjectURL(url);
}
