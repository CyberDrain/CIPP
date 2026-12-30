function Get-CIPPCopilotAIProviderCatalog {
    <#
    .SYNOPSIS
        The AI providers in the Microsoft 365 admin center's Copilot settings, keyed as CIPP names their access setting.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param()

    @(
        @{ Key = 'anthropicAccess'; Id = 'P_bbef1ffa-25db-4bb9-870d-afb22f41a4e9'; Label = 'Anthropic models in Copilot' }
        @{ Key = 'openAIAccess'; Id = 'P_f3b6cc45-2449-496f-b679-29bd6d01ee82'; Label = 'OpenAI models in Copilot' }
        @{ Key = 'spaceXAIAccess'; Id = 'P_44816c5d-5387-43ac-885d-c27378a2868a'; Label = 'SpaceXAI models in Copilot' }
        @{ Key = 'anthropicRetentionAccess'; Id = 'P_f9208cc6-6f8d-47a7-ac4a-6c6df612daba'; Label = 'Anthropic preview models with data retention in Copilot' }
        @{ Key = 'mistralAccess'; Id = 'P_815abded-2567-45ba-b6fe-8840450456c4'; Label = 'Mistral AI services in Copilot' }
        @{ Key = 'spaceXAIExternalAccess'; Id = 'P_fc718095-605e-4f76-8bbd-1910b7412a3e'; Label = 'SpaceXAI services in Copilot' }
        @{ Key = 'mistralOpenWeightAccess'; Id = 'P_c22444f1-875b-4151-ab0a-0f5868f60643'; Label = 'Mistral open-weight models in Copilot' }
        @{ Key = 'museAccess'; Id = 'P_aa719964-de21-4002-967f-91a60b0f1679'; Label = 'Muse models in Copilot' }
        @{ Key = 'beamAccess'; Id = 'P_e504bf74-0375-42a2-b62e-42cb008667ab'; Label = 'Beam models in Copilot' }
        @{ Key = 'nemotronAccess'; Id = 'P_22f4977b-c9b6-475e-bfec-20f9c1e71829'; Label = 'Nemotron models in Copilot' }
        @{ Key = 'deepSeekAccess'; Id = 'P_7e8214d0-c22f-45b2-8338-2ce95bedbb23'; Label = 'Copilot-1 DeepSeek models in Copilot' }
    )
}
