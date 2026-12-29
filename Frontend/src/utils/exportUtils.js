import { amountToIndianWords } from '../pages/customer/utils/amountInWords';

/**
 * Data Export & Print Utilities (CSV Export & ARPPB Green A4 Printable Invoice/Summary)
 */

export function exportToCSV(rows = [], columns = [], filename = 'export.csv') {
  if (!Array.isArray(rows) || rows.length === 0) {
    return false;
  }

  const headers = columns.map((col) => `"${String(col.header || col.label || col.key).replace(/"/g, '""')}"`);
  const csvLines = [headers.join(',')];

  rows.forEach((row) => {
    const values = columns.map((col) => {
      let rawVal = typeof col.exportAccessor === 'function'
        ? col.exportAccessor(row)
        : typeof col.accessor === 'function'
        ? col.accessor(row)
        : row?.[col.key];

      if (rawVal === null || rawVal === undefined) rawVal = '';
      if (Array.isArray(rawVal)) rawVal = rawVal.join('; ');
      if (typeof rawVal === 'object') rawVal = JSON.stringify(rawVal);

      const escaped = String(rawVal).replace(/"/g, '""');
      return `"${escaped}"`;
    });
    csvLines.push(values.join(','));
  });

  const csvString = '\uFEFF' + csvLines.join('\r\n');
  const blob = new Blob([csvString], { type: 'text/csv;charset=utf-8;' });
  const url = URL.createObjectURL(blob);

  const link = document.createElement('a');
  link.href = url;
  link.setAttribute('download', filename.endsWith('.csv') ? filename : `${filename}.csv`);
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  URL.revokeObjectURL(url);
  return true;
}

function escapeHtml(text) {
  return String(text ?? '—')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function parseNumericAmount(val) {
  if (typeof val === 'number' && Number.isFinite(val)) return val;
  const cleaned = String(val ?? '').replace(/[₹,\s]/g, '');
  const num = Number(cleaned);
  return Number.isFinite(num) ? num : null;
}

const WHEAT_SVG = `
<svg viewBox="0 0 120 64" fill="none" xmlns="http://www.w3.org/2000/svg" style="width:96px;height:48px;opacity:0.88;">
  <path d="M60 58V10" stroke="#D6ED92" stroke-width="2" stroke-linecap="round"/>
  <path d="M36 56C40 42 46 30 56 20" stroke="#D6ED92" stroke-width="1.4" stroke-linecap="round" opacity="0.55"/>
  <path d="M84 56C80 42 74 30 64 20" stroke="#D6ED92" stroke-width="1.4" stroke-linecap="round" opacity="0.55"/>
  <ellipse cx="52" cy="18" rx="4" ry="7.5" transform="rotate(-32 52 18)" fill="#D6ED92" opacity="0.92"/>
  <ellipse cx="50" cy="29" rx="4.2" ry="8" transform="rotate(-34 50 29)" fill="#D6ED92" opacity="0.82"/>
  <ellipse cx="48" cy="40" rx="4.2" ry="8" transform="rotate(-36 48 40)" fill="#D6ED92" opacity="0.72"/>
  <ellipse cx="68" cy="18" rx="4" ry="7.5" transform="rotate(32 68 18)" fill="#D6ED92" opacity="0.92"/>
  <ellipse cx="70" cy="29" rx="4.2" ry="8" transform="rotate(34 70 29)" fill="#D6ED92" opacity="0.82"/>
  <ellipse cx="72" cy="40" rx="4.2" ry="8" transform="rotate(36 72 40)" fill="#D6ED92" opacity="0.72"/>
  <ellipse cx="60" cy="9" rx="3.4" ry="6.2" fill="#D6ED92"/>
  <path d="M60 3L58 0M60 3L62 0M44 12L38 8M76 12L82 8" stroke="#D6ED92" stroke-width="1" stroke-linecap="round" opacity="0.6"/>
</svg>`;

export function printDocumentSummary(titleOrOptions, subtitleArg = '', sectionsArg = []) {
  let title = titleOrOptions;
  let subtitle = subtitleArg;
  let sections = Array.isArray(sectionsArg) ? sectionsArg : [];
  let portalLabel = 'Vendor & Middleman Portal';
  let docTypeLabel = 'OFFICIAL INVOICE';
  let docDateLabel = new Date().toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });
  let grandTotalNumeric = null;

  if (titleOrOptions && typeof titleOrOptions === 'object' && !Array.isArray(titleOrOptions)) {
    title = titleOrOptions.title || 'ARPPB Commercial Document';
    subtitle = titleOrOptions.subtitle || '';
    portalLabel = titleOrOptions.portalLabel || portalLabel;
    docTypeLabel = titleOrOptions.docType || (String(title).toLowerCase().includes('invoice') ? 'COMMERCIAL INVOICE' : 'OFFICIAL RECEIPT');
    docDateLabel = titleOrOptions.date || docDateLabel;
    sections = Array.isArray(titleOrOptions.sections) ? [...titleOrOptions.sections] : [];

    if (Array.isArray(titleOrOptions.metadata) && titleOrOptions.metadata.length > 0) {
      sections.push({
        heading: 'Transaction & Party Details',
        rows: titleOrOptions.metadata.map((m) => [m.label, m.value]),
      });
      const totalRow = titleOrOptions.metadata.find((m) =>
        /final.*amount|total.*amount|grand total|invoice amount|net.*payable/i.test(String(m.label || ''))
      );
      if (totalRow) {
        grandTotalNumeric = parseNumericAmount(totalRow.value);
      }
    }
    if (Array.isArray(titleOrOptions.items) && titleOrOptions.items.length > 0) {
      sections.push({
        heading: 'Product & Line Item Details',
        tableRows: titleOrOptions.items,
      });
    }
  }

  // Extract a 4-cell meta strip from first rows if available
  const firstRowsSec = sections.find((s) => Array.isArray(s.rows) && s.rows.length > 0);
  const metaStripRows = firstRowsSec ? firstRowsSec.rows.slice(0, 4) : [];
  const remainingFirstRows = firstRowsSec ? firstRowsSec.rows.slice(4) : [];

  // Separate financial summary rows from detail rows for the dark green Amount Summary card
  const amountPattern = /amount|subtotal|discount|tax|gst|charge|paid|due|balance|total|rate|cost/i;
  const amountSummaryRows = [];
  const detailRows = [];
  remainingFirstRows.forEach(([label, val]) => {
    if (amountPattern.test(String(label || ''))) {
      amountSummaryRows.push([label, val]);
      if (grandTotalNumeric === null && /total|final|net/i.test(String(label || ''))) {
        const parsed = parseNumericAmount(val);
        if (parsed !== null) grandTotalNumeric = parsed;
      }
    } else {
      detailRows.push([label, val]);
    }
  });

  const printWindow = window.open('', '_blank', 'width=960,height=780');
  if (!printWindow) {
    window.print();
    return;
  }

  const metaStripHtml = metaStripRows.length > 0
    ? `<div style="display:grid;grid-template-columns:repeat(${metaStripRows.length},minmax(0,1fr));gap:12px;background:rgba(227,235,214,0.72);border:1px solid #C9D8B4;border-radius:12px;padding:12px 16px;margin-bottom:16px;">
        ${metaStripRows.map(([k, v]) => `
          <div>
            <div style="font-size:10px;font-weight:700;text-transform:uppercase;letter-spacing:0.06em;color:#415B60;">${escapeHtml(k)}</div>
            <div style="font-size:12.5px;font-weight:700;color:#094C3D;margin-top:2px;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;">${escapeHtml(v)}</div>
          </div>`).join('')}
      </div>`
    : '';

  const splitCardsHtml = (detailRows.length > 0 || amountSummaryRows.length > 0)
    ? `<div style="display:grid;grid-template-columns:${detailRows.length > 0 && amountSummaryRows.length > 0 ? '1fr 1fr' : '1fr'};gap:14px;margin-bottom:16px;">
        ${detailRows.length > 0 ? `
          <div style="background:#FFFFFF;border:1px solid #E3EBD6;border-radius:12px;padding:14px 16px;">
            <div style="font-size:10.5px;font-weight:800;text-transform:uppercase;letter-spacing:0.06em;color:#094C3D;margin-bottom:10px;">Details &amp; Status</div>
            ${detailRows.map(([k, v]) => `
              <div style="display:flex;justify-content:space-between;gap:10px;padding:5px 0;border-bottom:1px solid #F3F6EC;font-size:12px;">
                <span style="color:#415B60;">${escapeHtml(k)}</span>
                <span style="color:#112E32;font-weight:600;text-align:right;">${escapeHtml(v)}</span>
              </div>`).join('')}
          </div>` : ''}
        ${amountSummaryRows.length > 0 ? `
          <div style="background:#094C3D;color:#FFFFFF;border-radius:12px;padding:16px;display:flex;flex-direction:column;justify-content:space-between;">
            <div>
              <div style="font-size:10.5px;font-weight:800;text-transform:uppercase;letter-spacing:0.08em;color:#D6ED92;margin-bottom:10px;">Amount Summary</div>
              ${amountSummaryRows.map(([k, v]) => `
                <div style="display:flex;justify-content:space-between;gap:10px;padding:4px 0;font-size:12px;">
                  <span style="color:rgba(255,255,255,0.82);">${escapeHtml(k)}</span>
                  <span style="font-weight:600;font-variant-numeric:tabular-nums;">${escapeHtml(v)}</span>
                </div>`).join('')}
            </div>
            ${grandTotalNumeric !== null ? `
              <div style="display:flex;justify-content:space-between;align-items:baseline;border-top:1px solid rgba(255,255,255,0.25);padding-top:10px;margin-top:10px;">
                <span style="font-size:11px;font-weight:800;text-transform:uppercase;letter-spacing:0.08em;color:#D6ED92;">Grand Total</span>
                <span style="font-size:18px;font-weight:800;color:#FFFFFF;">₹${grandTotalNumeric.toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
              </div>` : ''}
          </div>` : ''}
      </div>`
    : '';

  const remainingSectionsHtml = sections
    .filter((sec) => sec !== firstRowsSec)
    .map((sec) => {
      if (Array.isArray(sec.tableRows) && sec.tableRows.length > 0) {
        const cols = Object.keys(sec.tableRows[0]);
        return `
      <div style="margin-bottom:16px;border:1px solid #E3EBD6;border-radius:12px;background:#FFFFFF;overflow:hidden;">
        <div style="padding:10px 14px;background:#E3EBD6;color:#094C3D;font-size:10.5px;font-weight:800;text-transform:uppercase;letter-spacing:0.06em;border-bottom:1px solid #C9D8B4;">
          ${escapeHtml(sec.heading || 'Records')}
        </div>
        <table style="width:100%;border-collapse:collapse;font-size:12px;">
          <thead>
            <tr style="background:#F7FAF2;">
              ${cols.map((c) => `<th style="text-align:left;padding:8px 12px;color:#094C3D;border-bottom:1px solid #E3EBD6;font-size:10.5px;text-transform:uppercase;letter-spacing:0.04em;">${escapeHtml(c)}</th>`).join('')}
            </tr>
          </thead>
          <tbody>
            ${sec.tableRows.map((r) => `
              <tr>
                ${cols.map((c) => `<td style="padding:9px 12px;color:#112E32;border-bottom:1px solid #F1F5EA;font-weight:500;">${escapeHtml(r[c])}</td>`).join('')}
              </tr>`).join('')}
          </tbody>
        </table>
      </div>`;
      }
      return `
      <div style="margin-bottom:16px;border:1px solid #E3EBD6;border-radius:12px;background:#FFFFFF;padding:14px 16px;">
        <div style="font-size:10.5px;font-weight:800;text-transform:uppercase;letter-spacing:0.06em;color:#094C3D;margin-bottom:8px;border-bottom:1px solid #E3EBD6;padding-bottom:6px;">
          ${escapeHtml(sec.heading)}
        </div>
        <table style="width:100%;border-collapse:collapse;font-size:12px;">
          <tbody>
            ${(sec.rows || []).map(([label, value]) => `
              <tr>
                <td style="padding:5px 6px;color:#415B60;width:42%;border-bottom:1px solid #F3F6EC;">${escapeHtml(label)}</td>
                <td style="padding:5px 6px;color:#112E32;font-weight:600;border-bottom:1px solid #F3F6EC;">${escapeHtml(value)}</td>
              </tr>`).join('')}
          </tbody>
        </table>
      </div>`;
    })
    .join('');

  const wordsStripHtml = grandTotalNumeric !== null && grandTotalNumeric > 0
    ? `<div style="background:rgba(227,235,214,0.55);border:1px solid #094C3D;border-radius:12px;padding:10px 16px;display:flex;justify-content:space-between;align-items:center;gap:12px;margin-bottom:16px;">
        <span style="font-size:10.5px;font-weight:800;text-transform:uppercase;letter-spacing:0.06em;color:#094C3D;">Grand Total In Words</span>
        <span style="font-size:12px;font-weight:700;color:#112E32;text-align:right;">${escapeHtml(amountToIndianWords(grandTotalNumeric))}</span>
      </div>`
    : '';

  printWindow.document.write(`
    <!doctype html>
    <html>
      <head>
        <title>${escapeHtml(title)} - ARPPB</title>
        <style>
          * { box-sizing: border-box; -webkit-print-color-adjust: exact !important; print-color-adjust: exact !important; }
          body { font-family: 'Inter', 'Segoe UI', Roboto, Arial, sans-serif; color: #112E32; margin: 0; padding: 24px; background: #FBFAF1; }
          @media print {
            body { padding: 12px; background: #FBFAF1 !important; }
          }
        </style>
      </head>
      <body>
        <div style="max-width:860px;margin:0 auto;background:#FBFAF1;border:1px solid #C9D8B4;border-radius:14px;overflow:hidden;">
          <div style="background:#094C3D;color:#FFFFFF;padding:20px 24px;display:flex;align-items:center;justify-content:space-between;gap:16px;">
            <div style="display:flex;align-items:center;gap:12px;">
              <div style="width:44px;height:44px;border-radius:12px;background:#0D5E4C;border:1px solid rgba(214,237,146,0.45);color:#D6ED92;display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px;">AR</div>
              <div>
                <div style="font-size:22px;font-weight:800;letter-spacing:-0.02em;line-height:1;color:#FFFFFF;">ARPPB</div>
                <div style="font-size:10px;font-weight:600;color:#D6ED92;letter-spacing:0.08em;text-transform:uppercase;margin-top:4px;">Agricultural Marketplace &amp; Supply Chain</div>
              </div>
            </div>
            <div>${WHEAT_SVG}</div>
            <div style="text-align:right;">
              <div style="font-size:15px;font-weight:800;letter-spacing:0.04em;color:#FFFFFF;text-transform:uppercase;">${escapeHtml(docTypeLabel)}</div>
              <div style="font-size:11px;color:#D6ED92;margin-top:4px;">Date: <strong style="color:#FFFFFF;">${escapeHtml(docDateLabel)}</strong></div>
            </div>
          </div>

          <div style="padding:18px 24px;">
            <div style="margin-bottom:14px;">
              <div style="font-size:15px;font-weight:800;color:#094C3D;">${escapeHtml(title)}</div>
              ${subtitle ? `<div style="font-size:12px;color:#415B60;margin-top:2px;">${escapeHtml(subtitle)}</div>` : ''}
            </div>
            ${metaStripHtml}
            ${splitCardsHtml}
            ${remainingSectionsHtml}
            ${wordsStripHtml}
            <div style="margin-top:20px;padding-top:12px;border-top:1px solid #C9D8B4;display:flex;justify-content:space-between;font-size:11px;color:#415B60;">
              <span>Thank you for doing business with ARPPB Agricultural Marketplace.</span>
              <span style="font-weight:700;color:#094C3D;">${escapeHtml(portalLabel)}</span>
            </div>
          </div>
        </div>
      </body>
    </html>
  `);
  printWindow.document.close();
  printWindow.focus();
  setTimeout(() => {
    printWindow.print();
  }, 250);
}
