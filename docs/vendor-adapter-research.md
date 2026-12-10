# Vendor initialization adapter research

This is an evidence register, not a claim that vendor activation is implemented.

| Vendor | Public evidence found | Engineering decision / remaining gate |
|---|---|---|
| Hikvision | Official SADP documentation describes LAN discovery, first-time activation, IP/DHCP changes and password reset. Hikvision's official HiTools page lists SADP and Device Network SDK packages with developer guides/sample code for Windows and Linux. | Strongest documented adapter path. Obtain the appropriate SDK/API package, confirm redistribution/licensing and target OS support, then implement and qualify exact model/firmware families. SADP SDK availability is not proof that every camera/firmware supports identical activation behavior. |
| Dahua | An official Dahua deployment manual says initialization is available only on select models and only on the local LAN, using ConfigTool. | Do not infer a universal Dahua activation API. Obtain the applicable NetSDK/ConfigTool integration documentation and model/firmware support list before coding a native activation adapter. |
| CP PLUS | The official CP PLUS FAQ says a specific NVR API integration question should be confirmed with its project team; it also says offline firmware update uses protocols that need project-team confirmation. | Request camera-specific activation/network API documentation and SDK access from CP PLUS. The FAQ does not establish a general-purpose camera activation API. |
| Prama | Public Prama product information confirms the camera portfolio, but the public material reviewed did not provide a developer activation SDK/API contract. | Request official protocol/API/SDK documentation and licensing terms from Prama technical support. Do not assume Hikvision/CP PLUS compatibility from shared OEM appearance or branding. |
| Unknown / other ONVIF cameras | ONVIF discovery and device/network services are supported where the camera advertises and authorizes the relevant operations. | Keep generic ONVIF fallback. It cannot universally perform first-time activation or password creation. |

## Official references reviewed

- Hikvision SADP activation procedure: https://enpinfo.hikvision.com/hkwsen/unzip/20200602190713_90241_doc/GUID-64856ED5-DCB0-4787-B770-10AC9827DDD3.html
- Hikvision HiTools downloads and SDK descriptions: https://pro-av.hikvision.com/sa/support/tools/hitools/
- Hikvision ISAPI integration information: https://tpp.hikvision.com/tpp/IntegrationCenter
- Dahua SMB AI-powered Surveillance Deployment Manual: https://www.dahuasecurity.com/asset/upload/new_uploads/soft/20250925/4._Dahua_SMB_AI-powered_Surveillance_Solution_Deployment_Manual_1114.pdf
- CP PLUS official FAQ: https://cpplusworld.com/faq
- Prama India official site: https://www.pramaindia.in/

## Adapter acceptance gate

A vendor adapter is not considered implemented until the repository contains its documented protocol contract, dependency/license record, identity matching rules, capability and activation probes, safe write workflow, post-write verification, error mapping, automated fixtures, and a physical test record for each claimed hardware/firmware family.
