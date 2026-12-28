using System;
using System.Globalization;
using System.Text.RegularExpressions;
using QRCoder;

namespace AgriPurchaseBilling.Application.Helpers
{
    /// <summary>
    /// Single authoritative payment calculation, status normalization, and UTR validation helper
    /// shared across Customer, Vendor, Farmer, and Middleman payment flows.
    /// </summary>
    public static class PaymentCalculationHelper
    {
        private static readonly Regex UpiUtrRegex = new(@"^[A-Za-z0-9\-_]{6,40}$", RegexOptions.Compiled);
        private static readonly Regex BankRefRegex = new(@"^[A-Za-z0-9\-_/]{6,40}$", RegexOptions.Compiled);
        private static readonly Regex AlphaNumRegex = new(@"[A-Za-z0-9]", RegexOptions.Compiled);
        private static readonly Regex UpiIdRegex = new(@"^[A-Za-z0-9._\-]+@[A-Za-z0-9\-]+$", RegexOptions.Compiled);

        public readonly record struct PaymentBalanceSnapshot(
            decimal OrderTotal,
            decimal VerifiedPaidAmount,
            decimal PendingVerificationAmount,
            decimal RemainingBalance,
            decimal AvailableToPay,
            string PaymentStatus,
            bool CanMakePayment,
            string? PaymentRestrictionReason);

        public static PaymentBalanceSnapshot ComputeBalances(
            decimal orderTotal,
            decimal verifiedPaidRaw,
            decimal pendingVerificationRaw,
            string? paymentMethod,
            bool isCancelled,
            bool hasRejectedAttempt = false,
            string? fallbackStatus = null)
        {
            decimal total = Math.Max(0m, Math.Round(orderTotal, 2, MidpointRounding.AwayFromZero));
            decimal verified = Math.Min(total, Math.Max(0m, Math.Round(verifiedPaidRaw, 2, MidpointRounding.AwayFromZero)));
            decimal pending = Math.Max(0m, Math.Round(pendingVerificationRaw, 2, MidpointRounding.AwayFromZero));

            if (isCancelled)
            {
                return new PaymentBalanceSnapshot(
                    total,
                    verified,
                    0m,
                    0m,
                    0m,
                    "Cancelled",
                    false,
                    "Cannot submit payment for a cancelled or rejected order.");
            }

            decimal remaining = Math.Max(0m, total - verified);
            decimal availableToPay = Math.Max(0m, total - verified - pending);
            bool isCod = string.Equals(paymentMethod?.Trim(), "COD", StringComparison.OrdinalIgnoreCase);

            if (total > 0m && verified >= total)
            {
                return new PaymentBalanceSnapshot(
                    total,
                    verified,
                    pending,
                    0m,
                    0m,
                    "Paid",
                    false,
                    "This order is already paid in full.");
            }

            if (verified > 0m)
            {
                if (isCod)
                {
                    return new PaymentBalanceSnapshot(
                        total, verified, pending, remaining, availableToPay,
                        "Partially Paid", false,
                        "Cash on Delivery orders do not accept online or partial UTR payments.");
                }

                bool canPay = availableToPay > 0m;
                return new PaymentBalanceSnapshot(
                    total, verified, pending, remaining, availableToPay,
                    "Partially Paid", canPay,
                    canPay ? null : "Full remaining balance is already pending seller verification.");
            }

            if (isCod)
            {
                string codStatus = string.IsNullOrWhiteSpace(fallbackStatus) ? "Unpaid" : fallbackStatus.Trim();
                return new PaymentBalanceSnapshot(
                    total, verified, pending, remaining, availableToPay,
                    codStatus, false,
                    "Cash on Delivery orders do not accept online or partial UTR payments.");
            }

            if (pending > 0m)
            {
                bool canPay = availableToPay > 0m;
                return new PaymentBalanceSnapshot(
                    total, verified, pending, remaining, availableToPay,
                    "Pending Verification", canPay,
                    canPay ? null : "Full remaining balance is already pending seller verification.");
            }

            if (hasRejectedAttempt)
            {
                return new PaymentBalanceSnapshot(
                    total, verified, 0m, remaining, availableToPay,
                    "Rejected", availableToPay > 0m,
                    availableToPay > 0m ? null : "No remaining balance is payable for this order.");
            }

            string status = string.IsNullOrWhiteSpace(fallbackStatus) ? "Unpaid" : fallbackStatus.Trim();
            if (string.Equals(status, "Partial", StringComparison.OrdinalIgnoreCase))
            {
                status = "Partially Paid";
            }

            return new PaymentBalanceSnapshot(
                total, verified, 0m, remaining, availableToPay,
                status, availableToPay > 0m,
                availableToPay > 0m ? null : "No remaining balance is payable for this order.");
        }

        public static string? NormalizePaymentMethod(string? rawMethod)
        {
            if (string.IsNullOrWhiteSpace(rawMethod)) return null;
            string t = rawMethod.Trim();
            if (t.Equals("COD", StringComparison.OrdinalIgnoreCase) ||
                t.Contains("Cash on Delivery", StringComparison.OrdinalIgnoreCase))
            {
                return "COD";
            }
            if (t.Equals("BankTransfer", StringComparison.OrdinalIgnoreCase) ||
                t.Equals("Bank Transfer", StringComparison.OrdinalIgnoreCase) ||
                t.Equals("bank_transfer", StringComparison.OrdinalIgnoreCase) ||
                t.Equals("NEFT", StringComparison.OrdinalIgnoreCase) ||
                t.Equals("RTGS", StringComparison.OrdinalIgnoreCase) ||
                t.Equals("IMPS", StringComparison.OrdinalIgnoreCase))
            {
                return "BankTransfer";
            }
            if (t.Equals("UPI", StringComparison.OrdinalIgnoreCase))
            {
                return "UPI";
            }
            return null;
        }

        public static (bool IsValid, string? ErrorMessage) ValidateTransactionReference(string? reference, string? normalizedMethod)
        {
            string clean = (reference ?? string.Empty).Trim();
            if (clean.Length < 6 || clean.Length > 40)
            {
                return (false, "Enter a valid 6 to 40 character alphanumeric UTR / transaction reference.");
            }

            bool formatOk = string.Equals(normalizedMethod, "UPI", StringComparison.OrdinalIgnoreCase)
                ? UpiUtrRegex.IsMatch(clean)
                : BankRefRegex.IsMatch(clean);

            if (!formatOk || AlphaNumRegex.Matches(clean).Count < 6)
            {
                return (false, string.Equals(normalizedMethod, "UPI", StringComparison.OrdinalIgnoreCase)
                    ? "Enter a valid UPI UTR reference (6 to 40 characters, at least 6 alphanumeric characters; letters, digits, -, _ allowed)."
                    : "Enter a valid bank transaction reference (6 to 40 characters, at least 6 alphanumeric characters; letters, digits, -, _, / allowed).");
            }

            return (true, null);
        }

        /// <summary>
        /// Validates and normalizes an optional UPI ID (VPA) matching Farmer payment rules
        /// with extra guards against malformed handles (double dots, spaces, missing alphanumeric parts).
        /// </summary>
        public static (bool IsValid, string? NormalizedUpiId, string? ErrorMessage) NormalizeAndValidateUpiId(string? rawUpiId)
        {
            if (string.IsNullOrWhiteSpace(rawUpiId))
            {
                return (true, null, null);
            }

            string clean = rawUpiId.Trim();
            if (clean.Length > 255)
            {
                return (false, null, "UPI ID cannot exceed 255 characters.");
            }

            if (!UpiIdRegex.IsMatch(clean) || clean.Contains("..") || clean.StartsWith('.') || clean.StartsWith('-'))
            {
                return (false, null, "Invalid UPI ID format (e.g. username@upi).");
            }

            var parts = clean.Split('@');
            if (parts.Length != 2 ||
                !AlphaNumRegex.IsMatch(parts[0]) ||
                !AlphaNumRegex.IsMatch(parts[1]) ||
                parts[0].EndsWith('.') ||
                parts[1].StartsWith('-') ||
                parts[1].EndsWith('-'))
            {
                return (false, null, "Invalid UPI ID format (e.g. username@upi).");
            }

            return (true, clean, null);
        }

        /// <summary>
        /// Backward-compatible UPI payment intent URI builder (reused across Farmer, Vendor, and Middleman).
        /// </summary>
        public static string? BuildUpiQrData(string? upiId, string? sellerName) =>
            BuildUpiPaymentIntent(upiId, sellerName, amount: null, orderCode: null, transactionNote: null);

        /// <summary>
        /// Builds a URL-encoded direct UPI payment intent URI with invariant INR amount formatting.
        /// Never uses dummy IDs or hardcoded amounts.
        /// </summary>
        public static string? BuildUpiPaymentIntent(
            string? upiId,
            string? sellerName,
            decimal? amount = null,
            string? orderCode = null,
            string? transactionNote = null)
        {
            if (string.IsNullOrWhiteSpace(upiId)) return null;
            string cleanUpi = upiId.Trim();
            string cleanName = string.IsNullOrWhiteSpace(sellerName) ? "ARPPB Seller" : sellerName.Trim();

            var sb = new System.Text.StringBuilder();
            sb.Append("upi://pay?pa=").Append(Uri.EscapeDataString(cleanUpi));
            sb.Append("&pn=").Append(Uri.EscapeDataString(cleanName));

            if (amount.HasValue && amount.Value > 0m)
            {
                decimal rounded = Math.Round(amount.Value, 2, MidpointRounding.AwayFromZero);
                sb.Append("&am=").Append(rounded.ToString("0.00", CultureInfo.InvariantCulture));
            }

            sb.Append("&cu=INR");

            string? cleanCode = string.IsNullOrWhiteSpace(orderCode) ? null : orderCode.Trim();
            if (cleanCode != null)
            {
                sb.Append("&tr=").Append(Uri.EscapeDataString(cleanCode));
            }

            string? cleanNote = !string.IsNullOrWhiteSpace(transactionNote)
                ? transactionNote.Trim()
                : cleanCode != null
                    ? $"Order {cleanCode}"
                    : null;
            if (cleanNote != null)
            {
                sb.Append("&tn=").Append(Uri.EscapeDataString(cleanNote));
            }

            return sb.ToString();
        }

        /// <summary>
        /// Generates a local PNG QR code data URL (data:image/png;base64,...) from a UPI payment intent URI
        /// using QRCoder without sending any financial data to external services.
        /// </summary>
        public static string? GenerateUpiQrImageBase64(string? upiIntentUri)
        {
            if (string.IsNullOrWhiteSpace(upiIntentUri)) return null;

            using var generator = new QRCodeGenerator();
            using var qrData = generator.CreateQrCode(upiIntentUri.Trim(), QRCodeGenerator.ECCLevel.M);
            var pngQr = new PngByteQRCode(qrData);
            byte[] pngBytes = pngQr.GetGraphic(6);
            return $"data:image/png;base64,{Convert.ToBase64String(pngBytes)}";
        }
    }
}
