using AgriPurchaseBilling.Application.DTOs;
using Microsoft.OpenApi.Any;
using Microsoft.OpenApi.Models;
using Swashbuckle.AspNetCore.SwaggerGen;

namespace AgriPurchaseBilling.Api.Filters
{
    /// <summary>
    /// Ensures optional Farmer profile request fields display empty strings instead of
    /// Swagger UI auto-generated regex sample values (such as random phone numbers or PIN codes).
    /// </summary>
    public class FarmerProfileSwaggerSchemaFilter : ISchemaFilter
    {
        private static readonly HashSet<string> UpdateProfileEmptyExampleFields = new(StringComparer.OrdinalIgnoreCase)
        {
            "mobile",
            "alternateMobile",
            "profilePicture",
            "farmName",
            "totalLandArea",
            "soilType",
            "primaryCrops",
            "village",
            "mandal",
            "district",
            "state",
            "pinCode",
            "address"
        };

        private static readonly HashSet<string> UpdateBankEmptyExampleFields = new(StringComparer.OrdinalIgnoreCase)
        {
            "branchName",
            "accountType",
            "upiId"
        };

        public void Apply(OpenApiSchema schema, SchemaFilterContext context)
        {
            if (schema?.Properties == null)
            {
                return;
            }

            if (context.Type == typeof(UpdateFarmerProfileRequestDto))
            {
                ApplyEmptyExamples(schema.Properties, UpdateProfileEmptyExampleFields);

                if (schema.Properties.TryGetValue("mobile", out var mobileProp))
                {
                    mobileProp.Description = "Ignored on profile update; primary mobile can only be changed via the OTP change-mobile endpoints.";
                }

                if (schema.Properties.TryGetValue("alternateMobile", out var altMobileProp))
                {
                    altMobileProp.Description = "Optional 10-digit Indian mobile number (leave empty when not provided).";
                }

                if (schema.Properties.TryGetValue("pinCode", out var pinCodeProp))
                {
                    pinCodeProp.Description = "Optional 6-digit Indian PIN code (leave empty when not provided).";
                }
            }
            else if (context.Type == typeof(UpdateBankDetailsRequestDto))
            {
                ApplyEmptyExamples(schema.Properties, UpdateBankEmptyExampleFields);
            }
        }

        private static void ApplyEmptyExamples(IDictionary<string, OpenApiSchema> properties, HashSet<string> targetFields)
        {
            foreach (var (key, propSchema) in properties)
            {
                if (targetFields.Contains(key))
                {
                    propSchema.Example = new OpenApiString(string.Empty);
                }
            }
        }
    }
}
