# Architecture

Diagrams of the Speegile Analytics platform as it runs today (updated 03 Oct 2026). Each file holds one Mermaid diagram, rendered by GitHub and VS Code's Markdown preview.

| File | Shows |
|---|---|
| [highLevelSystemArch.md](highLevelSystemArch.md) | Services on Render, how they connect, what changed since the previous version |
| [renderdeploy.md](renderdeploy.md) | Render services, plans, deployment steps and known limits |
| [componentInteraction.md](componentInteraction.md) | Frontend components, backend endpoints, Superset and database |
| [userAuthFlow.md](userAuthFlow.md) | Login and session |
| [dashboardEmbeddingFlow.md](dashboardEmbeddingFlow.md) | How a dashboard is loaded and drawn (no longer an embedded iframe) |
| [uploadExcelFlow.md](uploadExcelFlow.md) | Sales / Stock / Purchase upload, step by step, with progress messages |
| [multiTenantDatabaseArch.md](multiTenantDatabaseArch.md) | `public` and `shinde_shoes` tables, procedures and the stock rule |
| [dataFlow.md](dataFlow.md) | End-to-end flow from login to dashboards and uploads |
| [securityArch.md](securityArch.md) | Security layers and known gaps |

Change history and explanations of individual changes are in [`../change-explanations`](../change-explanations).
