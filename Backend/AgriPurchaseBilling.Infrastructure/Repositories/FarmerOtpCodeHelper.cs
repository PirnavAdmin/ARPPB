using System;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Shared year-aware helper for formatting and resolving farmer OTP reference IDs (OTP-YYYY-NNN).
    /// Supports dynamic creation years and backwards-compatible lookup across year rollovers.
    /// </summary>
    internal static class FarmerOtpCodeHelper
    {
        public static string FormatOtpId(DateTime recordDate, long id)
        {
            int year = recordDate != default ? recordDate.Year : DateTime.UtcNow.Year;
            return $"OTP-{year}-{(id + 300):D3}";
        }

        public static bool TryParseDerivedSaleId(string? idOrCode, out long derivedId)
        {
            derivedId = 0;
            if (string.IsNullOrWhiteSpace(idOrCode)) return false;

            string[] parts = idOrCode.Trim().Split('-');
            if (parts.Length != 3 ||
                !parts[0].Equals("OTP", StringComparison.OrdinalIgnoreCase) ||
                parts[1].Length != 4 ||
                !int.TryParse(parts[1], out _))
            {
                return false;
            }

            if (long.TryParse(parts[2], out long parsedNum) && parsedNum > 0)
            {
                derivedId = parsedNum > 300 ? parsedNum - 300 : parsedNum;
                return true;
            }

            return false;
        }
    }
}
