import { z } from "zod";

const base64OfLength = (length: number) => z.string()
  .regex(/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/)
  .refine((value) => {
    const decoded = Buffer.from(value, "base64");
    return decoded.length === length && decoded.toString("base64") === value;
  });

const kdfParams = z.object({
  format: z.number().int(),
  memory: z.number().int().positive(),
  time: z.number().int().positive(),
  parallelism: z.number().int().positive(),
}).passthrough();

const registrationSchema = z.object({
  login_email: z.string().trim().toLowerCase().email().max(254),
  login_password: z.string().min(12),
  mk_password_wrap: base64OfLength(60),
  mk_password_wrap_salt: base64OfLength(16),
  mk_password_wrap_kdf_params: kdfParams,
  mk_recovery_wrap: base64OfLength(60),
  mk_recovery_wrap_salt: base64OfLength(16),
  mk_recovery_wrap_kdf_params: kdfParams,
  recovery_key_id: z.string().uuid().regex(
    /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
    "Must be a UUID v4",
  ),
});

export type RegistrationRequest = z.infer<typeof registrationSchema>;

export type RegistrationValidationResult =
  | { value: RegistrationRequest; errors: null }
  | { value: null; errors: Record<string, string> };

export function validateRegistrationRequest(body: unknown): RegistrationValidationResult {
  const parsed = registrationSchema.safeParse(body);
  if (parsed.success) return { value: parsed.data, errors: null };
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return { value: null, errors: { body: "Request body must be a JSON object" } };
  }

  const errors: Record<string, string> = {};
  for (const issue of parsed.error.issues) {
    const field = issue.path.length > 0 ? issue.path.join(".") : "body";
    errors[field] ??= issue.message;
  }
  return { value: null, errors };
}
