# Variables
RESOURCE_GROUP="rg-aks-nap-demo"
LOCATION="swedencentral"
SUBSCRIPTION_ID=$(az account show --query id -o tsv)

VNET_NAME="vnet-aks"
AKS_NODES_SUBNET_NAME="subnet-aks-nodes"
AKS_API_SUBNET_NAME="subnet-aks-api"
APPGW_SUBNET_NAME="subnet-appgw"
MGMT_SUBNET_NAME="subnet-mgmt"
VNET_ADDRESS_PREFIX="10.0.0.0/16"
AKS_NODES_SUBNET_ADDRESS_PREFIX="10.0.0.0/24"
AKS_API_SUBNET_ADDRESS_PREFIX="10.0.1.0/24"
APPGW_SUBNET_ADDRESS_PREFIX="10.0.2.0/24"
APPGW_PRIVATE_IP="10.0.2.10"
MGMT_SUBNET_ADDRESS_PREFIX="10.0.3.0/24"

AKS_MANAGED_IDENTITY_NAME="aks-identity"
NODE_SIZE="Standard_D8ds_v5"

AKS_CLUSTER_NAME="aks-nap-private"
AKS_SERVICE_CIDR="172.24.0.0/16"
AKS_DNS_SERVICE_IP="172.24.0.10"
AKS_POD_CIDR="172.16.0.0/13"

APPGW_NAME="appgw-aks"
APPGW_PIP_NAME="pip-appgw"

VM_PIP_NAME="pip-vm-mgmt"
VM_NAME="vm-mgmt"

# Create NSG for management subnet
MGMT_NSG_NAME="nsg-mgmt"

# Create resource group
az group create --name $RESOURCE_GROUP --location $LOCATION

# Create virtual network and subnet
az network vnet create \
  --resource-group $RESOURCE_GROUP \
  --name $VNET_NAME \
  --address-prefixes $VNET_ADDRESS_PREFIX

az network vnet subnet create \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $AKS_NODES_SUBNET_NAME \
  --address-prefixes $AKS_NODES_SUBNET_ADDRESS_PREFIX

az network vnet subnet create \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $AKS_API_SUBNET_NAME \
  --delegations Microsoft.ContainerService/managedClusters \
  --address-prefixes $AKS_API_SUBNET_ADDRESS_PREFIX

# Create Application Gateway subnet
az network vnet subnet create \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $APPGW_SUBNET_NAME \
  --address-prefixes $APPGW_SUBNET_ADDRESS_PREFIX

az network vnet subnet create \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $MGMT_SUBNET_NAME \
  --address-prefixes $MGMT_SUBNET_ADDRESS_PREFIX

az network nsg create \
  --resource-group $RESOURCE_GROUP \
  --name $MGMT_NSG_NAME \
  --location $LOCATION

# Allow SSH from internet
az network nsg rule create \
  --resource-group $RESOURCE_GROUP \
  --nsg-name $MGMT_NSG_NAME \
  --name AllowSSHFromInternet \
  --priority 100 \
  --source-address-prefixes Internet \
  --source-port-ranges '*' \
  --destination-address-prefixes '*' \
  --destination-port-ranges 22 \
  --access Allow \
  --protocol Tcp \
  --direction Inbound

# Associate NSG with management subnet
az network vnet subnet update \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $MGMT_SUBNET_NAME \
  --network-security-group $MGMT_NSG_NAME

az identity create \
    --resource-group $RESOURCE_GROUP \
    --name $AKS_MANAGED_IDENTITY_NAME \
    --location $LOCATION

IDENTITY_PRINCIPAL_ID=$(az identity show --resource-group $RESOURCE_GROUP --name $AKS_MANAGED_IDENTITY_NAME --query principalId -o tsv)


az role assignment create \
  --scope "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.Network/virtualNetworks/$VNET_NAME" \
  --role "Network Contributor" \
  --assignee $IDENTITY_PRINCIPAL_ID


az aks create \
    --name $CLUSTER_NAME \
    --resource-group $RESOURCE_GROUP \
    --location $LOCATION \
    --assign-identity "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.ManagedIdentity/userAssignedIdentities/$AKS_MANAGED_IDENTITY_NAME" \
    --network-dataplane cilium \
    --network-plugin azure \
    --network-plugin-mode overlay \
    --node-count 2 \
    --node-vm-size $NODE_SIZE \
    --pod-cidr $AKS_POD_CIDR \
    --service-cidr  $AKS_SERVICE_CIDR \
    --dns-service-ip $AKS_DNS_SERVICE_IP \
    --enable-private-cluster \
    --vnet-subnet-id "/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.Network/virtualNetworks/$VNET_NAME/subnets/$AKS_NODES_SUBNET_NAME" \
    --node-provisioning-mode Auto

# Get Application Gateway subnet ID
APPGW_SUBNET_ID=$(az network vnet subnet show \
  --resource-group $RESOURCE_GROUP \
  --vnet-name $VNET_NAME \
  --name $APPGW_SUBNET_NAME \
  --query id -o tsv)

# Create public IP for Application Gateway
az network public-ip create \
  --resource-group $RESOURCE_GROUP \
  --name $APPGW_PIP_NAME \
  --allocation-method Static \
  --sku Standard

# Create Application Gateway with both public and private frontend IPs
az network application-gateway create \
  --resource-group $RESOURCE_GROUP \
  --name $APPGW_NAME \
  --location $LOCATION \
  --sku Standard_v2 \
  --capacity 1 \
  --vnet-name $VNET_NAME \
  --subnet $APPGW_SUBNET_NAME \
  --public-ip-address $APPGW_PIP_NAME \
  --priority 100 \
  --private-ip-address $APPGW_PRIVATE_IP

# Get Application Gateway ID
APPGW_ID=$(az network application-gateway show \
  --resource-group $RESOURCE_GROUP \
  --name $APPGW_NAME \
  --query id -o tsv)

# Enable AGIC addon
az aks enable-addons \
  --resource-group $RESOURCE_GROUP \
  --name $CLUSTER_NAME \
  --addons ingress-appgw \
  --appgw-id $APPGW_ID

