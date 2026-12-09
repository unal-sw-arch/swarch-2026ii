from fastapi import HTTPException

UNITS = ["unidad", "kg", "litro"]


def check_product_unit(unit):
    if unit not in UNITS:
        raise HTTPException(status_code=400, detail="La unidad debe ser unidad, kg o litro")