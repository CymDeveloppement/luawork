-- Remplace data par une valeur calculée en Lua dans le script
return tool("set_data", function(input, valeur)
  return ok(valeur)
end)
