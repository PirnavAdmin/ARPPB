using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    /// <summary>
    /// Entity Framework Core repository for Farmer Notifications backed strictly by 'farmer_notifications'.
    /// Zero in-memory mock or hardcoded fallback data.
    /// </summary>
    public class FarmerNotificationRepository : IFarmerNotificationRepository
    {
        private readonly AppDbContext _context;
        private readonly ILogger<FarmerNotificationRepository> _logger;

        public FarmerNotificationRepository(
            AppDbContext context,
            ILogger<FarmerNotificationRepository> logger)
        {
            _context = context;
            _logger = logger;
        }

        public async Task<Farmer?> GetFarmerByUserIdAsync(long userId, CancellationToken cancellationToken = default)
        {
            if (userId <= 0) return null;

            try
            {
                return await _context.Farmers
                    .AsNoTracking()
                    .FirstOrDefaultAsync(f => f.UserId == userId || f.Id == userId, cancellationToken);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed resolving farmer for userId {UserId}.", userId);
                return null;
            }
        }

        public async Task<long> GetFarmerIdByUserIdAsync(long userId, CancellationToken cancellationToken = default)
        {
            var farmer = await GetFarmerByUserIdAsync(userId, cancellationToken);
            return farmer?.Id ?? 0;
        }

        public async Task<FarmerNotificationPagedResponseDto> GetNotificationsAsync(long farmerId, FarmerNotificationQueryDto query, CancellationToken ct = default)
        {
            var response = new FarmerNotificationPagedResponseDto
            {
                Page = query.Page > 0 ? query.Page : 1,
                PageSize = query.PageSize > 0 ? query.PageSize : 20
            };

            try
            {
                var queryable = _context.FarmerNotifications
                    .AsNoTracking()
                    .Where(n => n.FarmerId == farmerId && n.IsActive);

                queryable = ApplyCategoryFilter(queryable, query.Category);

                if (query.UnreadOnly == true)
                {
                    queryable = queryable.Where(n => !n.IsRead);
                }

                if (!string.IsNullOrWhiteSpace(query.Search))
                {
                    string search = query.Search.Trim().ToLower();
                    queryable = queryable.Where(n => n.Title.ToLower().Contains(search)
                                                  || n.Detail.ToLower().Contains(search)
                                                  || (n.TargetId != null && n.TargetId.ToLower().Contains(search))
                                                  || n.NotificationCode.ToLower().Contains(search));
                }

                response.TotalRecords = await queryable.CountAsync(ct);
                if (response.TotalRecords == 0)
                {
                    return response;
                }

                response.Items = await queryable
                    .OrderByDescending(n => n.CreatedAt)
                    .Skip((response.Page - 1) * response.PageSize)
                    .Take(response.PageSize)
                    .Select(n => new FarmerNotificationDto
                    {
                        Id = n.Id,
                        NotificationCode = n.NotificationCode,
                        FarmerId = n.FarmerId,
                        Title = n.Title,
                        Detail = n.Detail,
                        Category = n.Category,
                        Type = n.Type,
                        TargetPage = n.TargetPage,
                        TargetId = n.TargetId,
                        Read = n.IsRead,
                        ReadAt = n.ReadAt,
                        CreatedAt = n.CreatedAt
                    })
                    .ToListAsync(ct);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed loading notifications for farmerId {FarmerId}.", farmerId);
            }

            return response;
        }

        public async Task<FarmerNotificationStatsDto> GetStatsAsync(long farmerId, CancellationToken ct = default)
        {
            try
            {
                var baseQuery = _context.FarmerNotifications
                    .AsNoTracking()
                    .Where(n => n.FarmerId == farmerId && n.IsActive);

                int totalCount = await baseQuery.CountAsync(ct);
                if (totalCount == 0)
                {
                    return new FarmerNotificationStatsDto();
                }

                int unreadCount = await baseQuery.CountAsync(n => !n.IsRead, ct);
                int otpAlertsCount = await baseQuery.CountAsync(n => n.Category == "otp", ct);
                int actionRequiredCount = await baseQuery.CountAsync(
                    n => !n.IsRead && (n.Type == "warning" || n.Type == "danger" || n.Category == "otp"), ct);

                return new FarmerNotificationStatsDto
                {
                    TotalCount = totalCount,
                    UnreadCount = unreadCount,
                    OtpAlertsCount = otpAlertsCount,
                    ActionRequiredCount = actionRequiredCount
                };
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed loading stats for farmerId {FarmerId}.", farmerId);
                return new FarmerNotificationStatsDto();
            }
        }

        public async Task<bool> MarkReadAsync(long farmerId, string idOrCode, CancellationToken ct = default)
        {
            try
            {
                var entity = await FindNotificationAsync(farmerId, idOrCode, ct);
                if (entity == null) return false;

                entity.IsRead = true;
                entity.ReadAt = DateTime.UtcNow;
                entity.UpdatedAt = DateTime.UtcNow;
                await _context.SaveChangesAsync(ct);
                return true;
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed marking notification '{IdOrCode}' read.", idOrCode);
                return false;
            }
        }

        public async Task<int> MarkAllReadAsync(long farmerId, CancellationToken ct = default)
        {
            try
            {
                var unreadList = await _context.FarmerNotifications
                    .Where(n => n.FarmerId == farmerId && n.IsActive && !n.IsRead)
                    .ToListAsync(ct);

                if (unreadList.Count == 0) return 0;

                DateTime now = DateTime.UtcNow;
                foreach (var item in unreadList)
                {
                    item.IsRead = true;
                    item.ReadAt = now;
                    item.UpdatedAt = now;
                }

                await _context.SaveChangesAsync(ct);
                return unreadList.Count;
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed marking all notifications read for farmerId {FarmerId}.", farmerId);
                return 0;
            }
        }

        public async Task<bool> DismissAsync(long farmerId, string idOrCode, CancellationToken ct = default)
        {
            try
            {
                var entity = await FindNotificationAsync(farmerId, idOrCode, ct);
                if (entity == null) return false;

                entity.IsActive = false;
                entity.UpdatedAt = DateTime.UtcNow;
                await _context.SaveChangesAsync(ct);
                return true;
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "[FarmerNotificationRepository] Failed dismissing notification '{IdOrCode}'.", idOrCode);
                return false;
            }
        }

        public async Task<(long Id, string NotificationCode)> CreateAsync(long farmerId, CreateFarmerNotificationRequestDto request, CancellationToken ct = default)
        {
            int year = DateTime.UtcNow.Year;
            var lastCode = await _context.FarmerNotifications
                .Where(n => n.NotificationCode.StartsWith($"NOTIF-{year}-"))
                .OrderByDescending(n => n.NotificationCode)
                .Select(n => n.NotificationCode)
                .FirstOrDefaultAsync(ct);

            int nextNum = 1;
            if (!string.IsNullOrEmpty(lastCode))
            {
                var parts = lastCode.Split('-');
                if (parts.Length == 3 && int.TryParse(parts[2], out int parsed))
                {
                    nextNum = parsed + 1;
                }
            }

            string code = $"NOTIF-{year}-{nextNum:D4}";
            DateTime now = DateTime.UtcNow;

            var entity = new FarmerNotification
            {
                NotificationCode = code,
                FarmerId = farmerId,
                Title = request.Title,
                Detail = request.Detail,
                Category = string.IsNullOrWhiteSpace(request.Category) ? "general" : request.Category.ToLower(),
                Type = string.IsNullOrWhiteSpace(request.Type) ? "info" : request.Type.ToLower(),
                TargetPage = request.TargetPage,
                TargetId = request.TargetId,
                IsRead = false,
                IsActive = true,
                CreatedAt = now,
                UpdatedAt = now
            };

            await _context.FarmerNotifications.AddAsync(entity, ct);
            await _context.SaveChangesAsync(ct);
            return (entity.Id, entity.NotificationCode);
        }

        private Task<FarmerNotification?> FindNotificationAsync(long farmerId, string idOrCode, CancellationToken ct)
        {
            long.TryParse(idOrCode, out long parsedId);
            return _context.FarmerNotifications
                .FirstOrDefaultAsync(n => n.FarmerId == farmerId && n.IsActive &&
                    (n.NotificationCode == idOrCode || (parsedId > 0 && n.Id == parsedId)), ct);
        }

        private static IQueryable<FarmerNotification> ApplyCategoryFilter(IQueryable<FarmerNotification> queryable, string? category)
        {
            if (string.IsNullOrWhiteSpace(category) ||
                category.Equals("All", StringComparison.OrdinalIgnoreCase) ||
                category.StartsWith("All Alert", StringComparison.OrdinalIgnoreCase))
            {
                return queryable;
            }

            string cat = category.Trim().ToLower();
            if (cat.Contains("unread")) return queryable.Where(n => !n.IsRead);
            if (cat.Contains("otp") || cat.Contains("security")) return queryable.Where(n => n.Category == "otp");
            if (cat.Contains("sale") || cat.Contains("order")) return queryable.Where(n => n.Category == "sales");
            if (cat.Contains("payment")) return queryable.Where(n => n.Category == "payments");
            if (cat.Contains("stock") || cat.Contains("yield")) return queryable.Where(n => n.Category == "stock");
            return queryable.Where(n => n.Category.ToLower() == cat);
        }
    }
}
