using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using AgriPurchaseBilling.Application.DTOs;

namespace AgriPurchaseBilling.Api.Services
{
    public static class CustomerInvoicePdfGenerator
    {
        public static byte[] Generate(CustomerOrderDetailDto order)
        {
            var lines = new List<(string Text, bool Bold, int Size)>
            {
                ("AGRICONNECT ERP - TAX / PURCHASE INVOICE", true, 14),
                ($"Invoice No: INV-{order.OrderId}    Order ID: {order.OrderId}", true, 10),
                ($"Order Date: {order.OrderDate:dd MMM yyyy, hh:mm tt}    Status: {Sanitize(order.OrderStatus)}", false, 10),
                ("--------------------------------------------------------------------------------", false, 9),
                ("CUSTOMER DETAILS", true, 11),
                ($"Delivery Address: {Sanitize(order.DeliveryAddress)}", false, 9),
                ("--------------------------------------------------------------------------------", false, 9),
                ("SELLER & PRODUCT DETAILS", true, 11),
                ($"Seller: {Sanitize(order.SellerName)}", false, 10),
            };

            lines.Add((
                $"Product: {Sanitize(order.Product)} | Qty: {order.Quantity.ToString("0.##", CultureInfo.InvariantCulture)} {Sanitize(order.Unit)} x INR {order.UnitPrice.ToString("N2", CultureInfo.InvariantCulture)}",
                false,
                10));

            lines.Add(("--------------------------------------------------------------------------------", false, 9));
            lines.Add(("PAYMENT & SUMMARY", true, 11));
            lines.Add(($"Subtotal: INR {order.TotalAmount.ToString("N2", CultureInfo.InvariantCulture)}", false, 10));
            lines.Add(($"Grand Total: INR {order.TotalAmount.ToString("N2", CultureInfo.InvariantCulture)}", true, 11));
            lines.Add(($"Payment Method: {Sanitize(order.PaymentMethod ?? "N/A")}    Payment Status: {Sanitize(order.PaymentStatus ?? "Pending")}", false, 10));

            if (!string.IsNullOrWhiteSpace(order.TransactionId))
            {
                lines.Add(($"Transaction ID: {Sanitize(order.TransactionId)}", false, 10));
            }
            if (order.ExpectedDeliveryDate.HasValue)
            {
                lines.Add(($"Expected Delivery: {order.ExpectedDeliveryDate.Value:dd MMM yyyy}", false, 10));
            }

            lines.Add(("--------------------------------------------------------------------------------", false, 9));
            lines.Add(($"Generated on {DateTime.UtcNow:dd MMM yyyy HH:mm} UTC - AgriConnect Customer Portal", false, 8));

            return BuildPdfBytes(lines);
        }

        private static string Sanitize(string? input)
        {
            if (string.IsNullOrWhiteSpace(input)) return "-";
            var sb = new StringBuilder(input.Length);
            foreach (char c in input)
            {
                if (c >= 32 && c <= 126) sb.Append(c);
                else if (c == '\n' || c == '\r' || c == '\t') sb.Append(' ');
            }
            return sb.ToString().Trim();
        }

        private static string EscapePdfText(string text)
        {
            return text.Replace("\\", "\\\\").Replace("(", "\\(").Replace(")", "\\)");
        }

        private static byte[] BuildPdfBytes(List<(string Text, bool Bold, int Size)> lines)
        {
            var content = new StringBuilder();
            content.AppendLine("BT");
            int y = 760;
            foreach (var (text, bold, size) in lines)
            {
                if (y < 50) break;
                string font = bold ? "/F2" : "/F1";
                content.AppendLine($"{font} {size} Tf");
                content.AppendLine($"1 0 0 1 45 {y} Tm");
                content.AppendLine($"({EscapePdfText(text)}) Tj");
                y -= size + 7;
            }
            content.AppendLine("ET");

            byte[] streamBytes = Encoding.ASCII.GetBytes(content.ToString());

            using var ms = new MemoryStream();
            var offsets = new List<long>();

            void WriteAscii(string s)
            {
                byte[] b = Encoding.ASCII.GetBytes(s);
                ms.Write(b, 0, b.Length);
            }

            WriteAscii("%PDF-1.4\n");

            offsets.Add(ms.Position);
            WriteAscii("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");

            offsets.Add(ms.Position);
            WriteAscii("2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n");

            offsets.Add(ms.Position);
            WriteAscii("3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>\nendobj\n");

            offsets.Add(ms.Position);
            WriteAscii($"4 0 obj\n<< /Length {streamBytes.Length} >>\nstream\n");
            ms.Write(streamBytes, 0, streamBytes.Length);
            WriteAscii("\nendstream\nendobj\n");

            offsets.Add(ms.Position);
            WriteAscii("5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n");

            offsets.Add(ms.Position);
            WriteAscii("6 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\nendobj\n");

            long xrefPos = ms.Position;
            WriteAscii($"xref\n0 {offsets.Count + 1}\n");
            WriteAscii("0000000000 65535 f \n");
            foreach (long off in offsets)
            {
                WriteAscii($"{off:D10} 00000 n \n");
            }

            WriteAscii($"trailer\n<< /Size {offsets.Count + 1} /Root 1 0 R >>\nstartxref\n{xrefPos}\n%%EOF\n");
            return ms.ToArray();
        }
    }
}
