output "repository_urls" {
  description = "Image repository URLs, by repository name."
  value       = { for name, repo in aws_ecr_repository.this : name => repo.repository_url }
}

output "github_oidc_provider_arn" {
  description = "The account's GitHub Actions OIDC provider (created here, or the existing one that is only read)."
  value       = data.aws_iam_openid_connect_provider.github.arn
}
