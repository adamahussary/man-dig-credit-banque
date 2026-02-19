# 1. Chargement des packages
library(nasapower)
library(dplyr)
library(lubridate)

# 2. Paramètres de récupération (Exemple : Reims)
lat_lon <- c(49.25, 4.03) 
date_debut <- "2015-01-01"
date_fin   <- as.character(Sys.Date()) # Jusqu'à aujourd'hui en 2026

# 3. Récupération des données (Correction : community = "ag")
print("Récupération des données journalières sur la NASA POWER...")
raw_data <- get_power(
  community = "ag",
  lonlat = lat_lon,
  pars = c("T2M_MAX", "T2M_MIN", "T2M", "PRECTOTCORR"),
  dates = c(date_debut, date_fin),
  temporal_api = "daily"
)

# 4. Agrégation mensuelle
# On utilise YYYYMMDD qui est déjà une colonne Date générée par le package
meteo_mensuelle <- raw_data %>%
  mutate(annee_mois = floor_date(YYYYMMDD, "month")) %>%
  group_by(annee_mois) %>%
  summarise(
    precipitation_cum   = sum(PRECTOTCORR, na.rm = TRUE),
    temperature_max_cum = max(T2M_MAX, na.rm = TRUE),
    temperature_min_cum = min(T2M_MIN, na.rm = TRUE),
    temperature_moy_cum = mean(T2M, na.rm = TRUE)
  ) %>%
  ungroup()

# 5. Exportation en CSV
# Ce fichier possède désormais les noms exacts attendus par ta fonction
write.csv(meteo_mensuelle, "meteo_commande.csv", row.names = FALSE)

print(paste("Succès ! Le fichier 'meteo_commande.csv' a été créé avec", nrow(meteo_mensuelle), "mois."))