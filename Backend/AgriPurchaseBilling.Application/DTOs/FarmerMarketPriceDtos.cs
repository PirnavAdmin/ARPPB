using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace AgriPurchaseBilling.Application.DTOs
{
    /// <summary>
    /// Powers the State Filter dropdown at the top of Daily Mandi Market Prices page
    /// </summary>
    public class MarketPriceStateOptionDto
    {
        public string StateValue { get; set; } = "All";
        public string StateLabel { get; set; } = "All Regional & National Mandis";
        public int MandiCount { get; set; }
    }

    /// <summary>
    /// Multi-unit pricing conversions (Quintal, Kilogram, 75kg Bag, 50kg Bag)
    /// </summary>
    public class FarmerPriceUnitsDto
    {
        public decimal PerQuintal { get; set; }
        public decimal PerKg { get; set; }
        public decimal PerBag75Kg { get; set; }
        public decimal PerBag50Kg { get; set; }
        public string FormattedQuintal { get; set; } = string.Empty;
        public string FormattedKg { get; set; } = string.Empty;
        public string FormattedBag75Kg { get; set; } = string.Empty;
        public string FormattedBag50Kg { get; set; } = string.Empty;
    }

    /// <summary>
    /// Powers each commodity row in the Daily Mandi Market Prices data table
    /// </summary>
    public class FarmerMarketPriceItemDto
    {
        public string Id { get; set; } = string.Empty;
        public long NumericId { get; set; }
        public string Crop { get; set; } = string.Empty;
        public string Category { get; set; } = string.Empty;
        public string Variety { get; set; } = string.Empty;
        public string Grade { get; set; } = string.Empty;
        public string Market { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string State { get; set; } = string.Empty;
        public string Location { get; set; } = string.Empty;

        // Pricing in standard Quintals
        public decimal TodayPrice { get; set; }
        public decimal PrevPrice { get; set; }
        public decimal ChangeAmount { get; set; }
        public string Change { get; set; } = string.Empty;
        public decimal ChangePercentage { get; set; }
        public string ChangePercentageFormatted { get; set; } = string.Empty;
        public string Trend { get; set; } = "up";
        public string TrendLabel { get; set; } = string.Empty;
        public string TrendText { get; set; } = string.Empty;
        public bool IsUp { get; set; }
        public decimal MinPrice { get; set; }
        public decimal MaxPrice { get; set; }
        public decimal AvgPrice { get; set; }
        public string Unit { get; set; } = "qtl";
        public string LastUpdated { get; set; } = string.Empty;

        // Multi-Unit pricing breakdown (kg, 50kg bag, 75kg bag)
        public FarmerPriceUnitsDto Units { get; set; } = new();

        // Exactly 5 historical prices: [Day 5, Day 4, Day 3, Yesterday, Today]
        public List<decimal> History { get; set; } = new();
    }

    /// <summary>
    /// Powers the interactive "View Chart" modal showing exactly 5-day price movement trend
    /// </summary>
    public class FarmerMarketPriceChartDto
    {
        public string Id { get; set; } = string.Empty;
        public string Crop { get; set; } = string.Empty;
        public string Category { get; set; } = string.Empty;
        public string Variety { get; set; } = string.Empty;
        public string Grade { get; set; } = string.Empty;
        public string Market { get; set; } = string.Empty;
        public string District { get; set; } = string.Empty;
        public string State { get; set; } = string.Empty;
        public string Location { get; set; } = string.Empty;
        public decimal TodayPrice { get; set; }
        public decimal PrevPrice { get; set; }
        public decimal ChangeAmount { get; set; }
        public string Change { get; set; } = string.Empty;
        public decimal ChangePercentage { get; set; }
        public string ChangePercentageFormatted { get; set; } = string.Empty;
        public string Trend { get; set; } = "up";
        public string TrendLabel { get; set; } = string.Empty;
        public string TrendText { get; set; } = string.Empty;
        public bool IsUp { get; set; }
        public decimal MinPrice { get; set; }
        public decimal MaxPrice { get; set; }
        public decimal AvgPrice { get; set; }
        public string Unit { get; set; } = "qtl";
        public string LastUpdated { get; set; } = string.Empty;

        // Multi-Unit pricing breakdown
        public FarmerPriceUnitsDto Units { get; set; } = new();

        // Historical rates
        public List<decimal> History { get; set; } = new();

        // Data points for modal chart
        public List<MarketPriceChartDataPointDto> DataPoints { get; set; } = new();
    }

    public class MarketPriceChartDataPointDto
    {
        public int DayIndex { get; set; }
        public string DayLabel { get; set; } = string.Empty;
        public string FormattedDate { get; set; } = string.Empty;
        public decimal Rate { get; set; }
        public string RateFormatted { get; set; } = string.Empty;
        public int PercentageHeight { get; set; }

        // Day-to-Day Comparison Fields
        public decimal Change { get; set; }
        public string ChangeFormatted { get; set; } = string.Empty;
        public decimal ChangePercentage { get; set; }
        public string ChangePercentageFormatted { get; set; } = string.Empty;
        public string Trend { get; set; } = "stable"; // "up", "down", "stable"
        public string TrendLabel { get; set; } = string.Empty; // e.g. "Up (+₹600)" or "Down (-₹600)"
        public string TrendText { get; set; } = string.Empty; // e.g. "Increased by ₹600" or "Decreased by ₹600"
        public bool IsUp { get; set; }
        public bool IsToday { get; set; }
        public bool IsLatest { get; set; }
    }

    /// <summary>
    /// Filter parameters for market prices list
    /// </summary>
    public class FarmerMarketPriceFilterDto
    {
        public string? State { get; set; }
        public string? Search { get; set; }
        public string? Category { get; set; }
        public int Page { get; set; } = 1;
        public int Limit { get; set; } = 50;
    }

    /// <summary>
    /// Data Transfer Objects for Data.gov.in Agmarknet API response deserialization
    /// </summary>
    public class DataGovInResponseDto
    {
        [JsonPropertyName("status")]
        public string? Status { get; set; }

        [JsonPropertyName("total")]
        public int Total { get; set; }

        [JsonPropertyName("count")]
        public int Count { get; set; }

        [JsonPropertyName("records")]
        public List<DataGovInRecordDto> Records { get; set; } = new();
    }

    public class DataGovInRecordDto
    {
        [JsonPropertyName("state")]
        public string? State { get; set; }

        [JsonPropertyName("district")]
        public string? District { get; set; }

        [JsonPropertyName("market")]
        public string? Market { get; set; }

        [JsonPropertyName("commodity")]
        public string? Commodity { get; set; }

        [JsonPropertyName("variety")]
        public string? Variety { get; set; }

        [JsonPropertyName("grade")]
        public string? Grade { get; set; }

        [JsonPropertyName("arrival_date")]
        public string? ArrivalDate { get; set; }

        [JsonPropertyName("min_price")]
        [JsonConverter(typeof(FlexibleDecimalConverter))]
        public decimal MinPrice { get; set; }

        [JsonPropertyName("max_price")]
        [JsonConverter(typeof(FlexibleDecimalConverter))]
        public decimal MaxPrice { get; set; }

        [JsonPropertyName("modal_price")]
        [JsonConverter(typeof(FlexibleDecimalConverter))]
        public decimal ModalPrice { get; set; }
    }

    public class FlexibleDecimalConverter : JsonConverter<decimal>
    {
        public override decimal Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        {
            if (reader.TokenType == JsonTokenType.Number)
            {
                return reader.GetDecimal();
            }

            if (reader.TokenType == JsonTokenType.String)
            {
                var stringVal = reader.GetString();
                if (decimal.TryParse(stringVal, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out decimal parsed))
                {
                    return parsed;
                }
            }

            return 0m;
        }

        public override void Write(Utf8JsonWriter writer, decimal value, JsonSerializerOptions options)
        {
            writer.WriteNumberValue(value);
        }
    }
}
