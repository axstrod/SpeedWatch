"""FasTrak bridges, express lanes and toll roads in California: ends, prices and rules.
Checked against each operator's own page. Prices that move with traffic get no number,
because the app can't know them: the sign at the entrance decides."""

CHECKED = "2026-12-30"

# Two-axle prices per crossing by start date. "until" is the last day we know the price for.
# https://mtc.ca.gov/about-mtc/authorities/bay-area-toll-authority/2026-toll-increase-high-occupancy-vehicle-hov-policy-updates
# https://www.bayareafastrak.org/en/cms/news-detail-article33.shtml
SCHEDULES = {
    "bayBridges": {"until": "2030-12-31", "steps": [
        {"from": "2026-01-01", "tag": 8.50, "plate": 8.50, "invoice": 8.50, "carpool": 4.25},
        {"from": "2027-01-01", "tag": 9.00, "plate": 9.25, "invoice": 10.00, "carpool": 4.50},
        {"from": "2028-01-01", "tag": 9.50, "plate": 9.75, "invoice": 10.50, "carpool": 4.75},
        {"from": "2029-01-01", "tag": 10.00, "plate": 10.25, "invoice": 11.00, "carpool": 5.00},
        {"from": "2030-01-01", "tag": 10.50, "plate": 10.75, "invoice": 11.50, "carpool": 5.25}]},
    "goldenGate": {"until": "2027-06-30", "steps": [
        {"from": "2026-07-01", "tag": 10.25, "plate": 10.50, "invoice": 11.25, "carpool": 8.25}]},
}

BATA_CARPOOL = "Carpool price: 3 or more people, in the carpool lane, with a FasTrak Flex tag set to 3. Monday to Friday, 5 to 10 AM and 3 to 7 PM. Motorcycles get it too."
BAY = "https://www.bayareafastrak.org/en/toll-locations/"
E511 = "https://511.org/travel/express-lanes/"
WEEKDAYS = "Monday to Friday, 5 AM to 8 PM. Free at other times and on major holidays."
FREE2 = ["Carpools of 2 or more and motorcycles: free", "Driving alone: full toll"]
HALF2 = ["Carpools of 3 or more and motorcycles: free", "2 people: half price", "Driving alone: full toll"]
FLEX = "Every car needs a FasTrak tag during toll hours. Carpools need a FasTrak Flex tag set to the number of people."


def bridge(id, name, road, way, parts, page):
    return dict(id=id, kind="bridge", name=name, road=road, where=f"Toll {way} only", hours="All day, every day",
                schedule="bayBridges", rules=[BATA_CARPOOL], tag="No cash. Without FasTrak or a license plate account, a bill comes by mail.",
                source=BAY + page, parts=parts)


def express(id, name, road, where, hours, rules, tag, source, parts):
    return dict(id=id, kind="express", name=name, road=road, where=where, hours=hours, rules=rules, tag=tag, source=source, parts=parts)


def tollroad(id, name, road, where, parts, tag, source):
    return dict(id=id, kind="road", name=name, road=road, where=where, hours="All day, every day", rules=[], tag=tag, source=source, parts=parts)


TCA = "No cash booths. Without FasTrak or an account, pay online within 5 days of the drive."
TCA_URL = "https://thetollroads.com/"

FACILITIES = [
    bridge("bay", "Bay Bridge", "I-80", "westbound, into San Francisco",
           [("80", "WB", ("pm", "ALA", 2.0), ("pm", "SF", 5.1))], "san-francisco-oakland-bridge.shtml"),
    dict(id="goldengate", kind="bridge", name="Golden Gate Bridge", road="US-101", where="Toll southbound only, into San Francisco",
         hours="All day, every day", schedule="goldenGate",
         rules=["Carpool price: 3 or more people, in the carpool lane, with a FasTrak tag. Monday to Friday, 5 to 9 AM and 4 to 6 PM. Motorcycles get it too."],
         tag="No cash. Without FasTrak or a license plate account, a bill comes by mail.", source=BAY + "golden-gate-bridge.shtml",
         parts=[("nhs", "SF_SF_GOLDEN GATE BR_P")]),
    bridge("sanmateo", "San Mateo-Hayward Bridge", "SR-92", "westbound",
           [("92", "WB", ("pm", "ALA", 2.6), ("pm", "SM", 14.4))], "san-mateo-hayward-bridge.shtml"),
    bridge("dumbarton", "Dumbarton Bridge", "SR-84", "westbound",
           [("84", "SB", ("pm", "ALA", 3.0), ("pm", "SM", 28.4))], "dumbarton-bridge.shtml"),
    bridge("richmond", "Richmond-San Rafael Bridge", "I-580", "westbound",
           [("580", "WB", ("pm", "CC", 5.6), ("pm", "MRN", 2.6))], "richmond-san-rafael-bridge.shtml"),
    bridge("carquinez", "Carquinez Bridge", "I-80", "eastbound",
           [("80", "EB", ("pm", "CC", 13.5), ("pm", "SOL", 1.1))], "carquinez-bridge.shtml"),
    bridge("benicia", "Benicia-Martinez Bridge", "I-680", "northbound",
           [("680", "NB", ("pm", "CC", 25.0), ("pm", "SOL", 0.9))], "benicia-martinez-bridge.shtml"),
    bridge("antioch", "Antioch Bridge", "SR-160", "toward Rio Vista",
           [("160", "NB", ("pm", "CC", 0.8), ("pm", "SAC", 1.3))], "antioch-bridge.shtml"),

    express("x80", "I-80 Express Lanes", "I-80", "Both ways, Red Top Road (Fairfield) to Leisure Town Road (Vacaville)",
            "Every day, 5 AM to 8 PM. Free at other times and on major holidays.", HALF2, FLEX, E511 + "i-80-express-lanes",
            [("80", "EB", ("pm", "SOL", 11.481), ("pm", "SOL", 30.2)), ("80", "WB", ("pm", "SOL", 30.2), ("pm", "SOL", 12.456))]),
    express("x580", "I-580 Express Lanes", "I-580", "Both ways, Pleasanton to Greenville Road (Livermore)", WEEKDAYS, FREE2, FLEX,
            E511 + "i-580-express-lanes",
            [("580", "EB", ("pm", "ALA", 18.913), ("pm", "ALA", 8.762, "R")), ("580", "WB", ("pm", "ALA", 8.654, "R"), ("pm", "ALA", 20.572))]),
    express("x680cc", "I-680 Contra Costa Express Lanes", "I-680",
            "Southbound: Martinez to San Ramon. Northbound: San Ramon to Walnut Creek.", WEEKDAYS, FREE2, FLEX,
            E511 + "i-680-contra-costa-express-lanes",
            [("680", "SB", ("at", "CC", "MARINA VISTA"), ("at", "ALA", "ALCOSTA BLVD")),
             ("680", "NB", ("at", "ALA", "ALCOSTA BLVD"), ("at", "CC", "CO_LIVORNA RD"))]),
    express("x680sunol", "I-680 Sunol Express Lanes", "I-680",
            "Southbound: Sunol to Calaveras Boulevard (Milpitas). Northbound: Grimmer Boulevard (Fremont) to Sunol.", WEEKDAYS, FREE2, FLEX,
            E511 + "i-680-sunol-express-lanes",
            [("680", "SB", ("meets", "84"), ("meets", "237")), ("680", "NB", ("at", "ALA", "GRIMMER BLVD"), ("meets", "84"))]),
    express("x880", "I-880 Express Lanes", "I-880",
            "Southbound: Hegenberger Road (Oakland) to Milpitas. Northbound: Milpitas to San Leandro.", WEEKDAYS, HALF2, FLEX,
            E511 + "i-880-express-lanes",
            [("880", "SB", ("pm", "ALA", 25.325), ("pm", "SCL", 8.471)), ("880", "NB", ("pm", "ALA", 0.969, "R"), ("pm", "ALA", 19.135))]),
    express("x101", "US-101 Express Lanes", "US-101", "Both ways, I-380 (South San Francisco) to Sunnyvale, with a short part of SR-85 in Mountain View",
            WEEKDAYS, HALF2, FLEX, E511 + "us-101-express-lanes",
            [("101", "NB", ("at", "SCL", "MATHILDA AVE"), ("meets", "380")), ("101", "SB", ("meets", "380"), ("at", "SCL", "MATHILDA AVE")),
             ("85", "NB", ("pm", "SCL", 23.3, "R"), ("pm", "SCL", 23.9, "R")), ("85", "SB", ("pm", "SCL", 23.9, "R"), ("pm", "SCL", 22.7, "R"))]),
    express("x237", "SR-237 Express Lanes", "SR-237", "Both ways, Sunnyvale to I-880 (Milpitas)", WEEKDAYS, HALF2, FLEX, E511 + "sr-237-express-lanes",
            [("237", "EB", ("pm", "SCL", 3.4), ("pm", "SCL", 9.216, "R")), ("237", "WB", ("pm", "SCL", 9.244, "R"), ("pm", "SCL", 4.08))]),

    express("xla10", "I-10 Metro ExpressLanes", "I-10", "Both ways, Alameda Street (downtown Los Angeles) to I-605", "All day, every day",
            ["Carpools of 3 or more and motorcycles: free", "2 people: free, except weekdays 5 to 9 AM and 4 to 7 PM", "Driving alone: full toll"],
            "Cars need a FasTrak account, and carpools a FasTrak Flex tag. Without one, a bill comes with a fee added.",
            "https://www.metroexpresslanes.net/how-it-works/using-metro-expresslanes/",
            [("10S", "EB", ("pm", "LA", 16.968), ("pm", "LA", 27.96)), ("10", "EB", ("pm", "LA", 27.963), ("pm", "LA", 30.995)),
             ("10", "WB", ("pm", "LA", 31.293), ("pm", "LA", 27.784)), ("10S", "WB", ("pm", "LA", 27.778), ("pm", "LA", 16.968))]),
    express("xla110", "I-110 Metro ExpressLanes", "I-110", "Both ways, Adams Boulevard (Los Angeles) to Harbor Gateway Transit Center", "All day, every day",
            FREE2, "Cars need a FasTrak account, and carpools a FasTrak Flex tag. Without one, a bill comes with a fee added.",
            "https://www.metroexpresslanes.net/how-it-works/using-metro-expresslanes/",
            [("110", "NB", ("pm", "LA", 10.57), ("pm", "LA", 20.235)), ("110", "SB", ("pm", "LA", 20.249), ("pm", "LA", 10.57))]),
    express("xsb10", "SB Express Lanes", "I-10", "Both ways, Los Angeles county line to I-15 (Ontario)", None,
            ["Carpools of 3 or more and motorcycles: free", "Everyone else: full toll"],
            "Carpools need a FasTrak Flex tag set to 3+. Without FasTrak, you can pay online within 5 days.", "https://www.sbexpresslanes.com/qa/",
            [("10", "EB", ("pm", "SBD", 0.0), ("meets", "15")), ("10", "WB", ("meets", "15"), ("pm", "SBD", 0.0))]),
    express("x91", "91 Express Lanes", "SR-91", "Both ways, SR-55 (Anaheim) to I-15 (Corona)", None,
            ["3 or more people: free in the 3+ lane, but half price eastbound on weekdays from 4 to 6 PM", "Everyone else: full toll"],
            "Every car needs a FasTrak tag.", "https://www.octa.net/91-Express-Lanes/Toll-Policies/",
            [("91", "EB", ("pm", "ORA", 9.19, "R"), ("pm", "RIV", 7.514)), ("91", "WB", ("pm", "RIV", 7.23), ("pm", "ORA", 9.19, "R"))]),
    express("x405", "405 Express Lanes", "I-405", "Both ways, SR-73 (Costa Mesa) to I-605", "All day, every day",
            ["Carpools of 3 or more and motorcycles: free", "2 people: free outside peak hours. Peak is weekdays 6 to 10 AM and 2 to 7 PM, weekends 1 to 7 PM", "Driving alone: full toll"],
            "Every vehicle needs a FasTrak tag. Carpools need one that switches.",
            "https://octa.net/media/k2slow5y/405-express-lanes-brochure_eng.pdf",
            [("405", "NB", ("pm", "ORA", 10.2), ("pm", "ORA", 24.0)), ("405", "SB", ("pm", "ORA", 24.0), ("pm", "ORA", 10.2))]),
    express("xriv15", "15 Express Lanes (Riverside)", "I-15", "Both ways, Cajalco Road (Corona) to SR-60", None,
            ["Motorcycles: free", "Carpools of 3 or more: half price", "Everyone else: full toll"],
            "Every car needs a FasTrak tag. Carpools need a FasTrak Flex tag set to 3.", "https://www.riversideexpress.com/information",
            [("15", "NB", ("pm", "RIV", 36.8), ("pm", "RIV", 51.4)), ("15", "SB", ("pm", "RIV", 51.38), ("pm", "RIV", 36.8))]),
    express("xsd15", "I-15 Express Lanes (San Diego)", "I-15", "Both ways, SR-163 to SR-78 (Escondido)", None,
            ["Carpools of 2 or more and motorcycles: free", "Driving alone: toll"],
            "Driving alone needs a FasTrak tag. Carpools don't.", "https://511sd.com/fastrak511sd/how-to-use-the-I-15-Express-Lanes",
            [("15S", "NB", ("pm", "SD", 11.89), ("pm", "SD", 30.856)), ("15S", "SB", ("pm", "SD", 30.856), ("pm", "SD", 11.89))]),

    tollroad("t73", "73 Toll Road", "SR-73", "Both ways, Laguna Niguel to MacArthur Boulevard (Newport Beach)",
             [("73", d, ("pm", "ORA", a), ("pm", "ORA", b)) for d, a, b in (("NB", 11.8, 24.0), ("SB", 24.0, 11.8))], TCA, TCA_URL),
    tollroad("t133", "133 Toll Road", "SR-133", "Both ways, I-5 to the 241 (Irvine)",
             [("133", "NB", ("meets", "5"), ("end", -1)), ("133", "SB", ("end", -1), ("meets", "5"))], TCA, TCA_URL),
    tollroad("t241", "241 Toll Road", "SR-241", "Both ways, Oso Parkway (Rancho Santa Margarita) to SR-91",
             [("241", "NB", ("end", 0), ("end", -1)), ("241", "SB", ("end", -1), ("end", 0))], TCA, TCA_URL),
    tollroad("t261", "261 Toll Road", "SR-261", "Both ways, Irvine Boulevard to the 241",
             [("261", "NB", ("pm", "ORA", 1.64), ("end", -1)), ("261", "SB", ("end", -1), ("pm", "ORA", 1.64))], TCA, TCA_URL),
    tollroad("t125", "SR-125 Toll Road (South Bay Expressway)", "SR-125", "Both ways, SR-905 (Otay Mesa) to SR-54 (Spring Valley)",
             [("125", "NB", ("end", 0), ("meets", "54")), ("125", "SB", ("meets", "54"), ("end", 0))],
             "FasTrak gets the best price. Paying at the booth or afterward costs more.",
             "https://www.sandag.org/projects-and-programs/roads-and-highways/fastrak"),
]
