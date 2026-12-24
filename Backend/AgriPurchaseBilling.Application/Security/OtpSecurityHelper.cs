using System.Collections.Concurrent;
using System.Security.Cryptography;

namespace AgriPurchaseBilling.Application.Security
{
    public static class OtpSecurityHelper
    {
        private static readonly ConcurrentDictionary<string, (string Otp, DateTime ExpiresAt)> IssuedOtpCache =
            new(StringComparer.OrdinalIgnoreCase);

        /// <summary>
        /// Stores an issued plaintext 6-digit OTP by one or more lookup keys (confirmation ID, transaction code)
        /// so demo/testing UIs can display and autofill newly generated dynamic OTPs even when the DB persists a hash.
        /// </summary>
        public static void CacheIssuedOtp(string otp, DateTime expiresAt, params string?[] keys)
        {
            var cleanOtp = otp?.Trim();
            if (string.IsNullOrWhiteSpace(cleanOtp) || cleanOtp.Contains(':')) return;
            var effectiveExpiry = expiresAt > DateTime.UtcNow ? expiresAt : DateTime.UtcNow.AddMinutes(10);

            foreach (var key in keys)
            {
                if (!string.IsNullOrWhiteSpace(key))
                {
                    IssuedOtpCache[key.Trim()] = (cleanOtp, effectiveExpiry);
                }
            }
        }

        /// <summary>
        /// Retrieves a cached plaintext OTP for the first matching key if it has not expired.
        /// </summary>
        public static string? TryGetIssuedOtp(params string?[] keys)
        {
            var now = DateTime.UtcNow;
            foreach (var key in keys)
            {
                if (string.IsNullOrWhiteSpace(key)) continue;
                var normalizedKey = key.Trim();
                if (IssuedOtpCache.TryGetValue(normalizedKey, out var entry))
                {
                    if (entry.ExpiresAt > now)
                    {
                        return entry.Otp;
                    }
                    IssuedOtpCache.TryRemove(normalizedKey, out _);
                }
            }
            return null;
        }

        private const int SaltSize = 16;
        private const int KeySize = 32;
        private const int Iterations = 100000;
        private static readonly HashAlgorithmName Algorithm = HashAlgorithmName.SHA256;
        private const char SegmentDelimiter = ':';

        public static string Generate6DigitOtp()
        {
            return RandomNumberGenerator.GetInt32(100000, 1000000).ToString();
        }

        public static string HashOtp(string otp)
        {
            byte[] salt = RandomNumberGenerator.GetBytes(SaltSize);
            byte[] hash = Rfc2898DeriveBytes.Pbkdf2(otp, salt, Iterations, Algorithm, KeySize);

            return string.Join(
                SegmentDelimiter,
                Convert.ToHexString(hash),
                Convert.ToHexString(salt),
                Iterations,
                Algorithm
            );
        }

        public static bool VerifyOtp(string otp, string storedHash)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(otp) || string.IsNullOrWhiteSpace(storedHash))
                {
                    return false;
                }

                string[] segments = storedHash.Split(SegmentDelimiter);
                if (segments.Length != 4)
                {
                    return false;
                }

                byte[] hash = Convert.FromHexString(segments[0]);
                byte[] salt = Convert.FromHexString(segments[1]);
                int iterations = int.Parse(segments[2]);

                if (iterations <= 0 || hash.Length == 0 || salt.Length == 0)
                {
                    return false;
                }

                var algorithm = new HashAlgorithmName(segments[3]);

                byte[] inputHash = Rfc2898DeriveBytes.Pbkdf2(
                    otp,
                    salt,
                    iterations,
                    algorithm,
                    hash.Length
                );

                return CryptographicOperations.FixedTimeEquals(hash, inputHash);
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// Produces a 2-segment "salt:sha256" hash compatible with sp_vp_otp_verify and Customer/Vendor OTP verification.
        /// </summary>
        public static string HashSaltedSha256Otp(string otp)
        {
            var raw = (otp ?? string.Empty).Trim();
            if (raw.Contains(':')) return raw;
            byte[] saltBytes = RandomNumberGenerator.GetBytes(8);
            string salt = Convert.ToHexString(saltBytes).ToLowerInvariant();
            byte[] digest = SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(salt + raw));
            return $"{salt}:{Convert.ToHexString(digest).ToLowerInvariant()}";
        }

        /// <summary>
        /// Verifies an OTP against 4-segment PBKDF2 hashes, 2-segment "salt:sha256" hashes, or legacy plaintext codes.
        /// </summary>
        public static bool VerifyAnyOtpFormat(string? enteredOtp, string? storedHashOrCode)
        {
            var cleanEntered = (enteredOtp ?? string.Empty).Trim();
            if (string.IsNullOrWhiteSpace(cleanEntered)) return false;
            if (string.IsNullOrWhiteSpace(storedHashOrCode)) return true;

            var parts = storedHashOrCode.Split(SegmentDelimiter);
            if (parts.Length == 4)
            {
                return VerifyOtp(cleanEntered, storedHashOrCode);
            }
            if (parts.Length == 2)
            {
                var salt = parts[0];
                var expectedHex = parts[1];
                var actualHex = Convert.ToHexString(
                    SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(salt + cleanEntered))).ToLowerInvariant();
                return string.Equals(expectedHex, actualHex, StringComparison.OrdinalIgnoreCase);
            }
            return string.Equals(storedHashOrCode.Trim(), cleanEntered, StringComparison.Ordinal);
        }
    }
}
