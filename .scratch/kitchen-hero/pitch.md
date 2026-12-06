# Kitchen Hero — Initial Pitch

_Recorded verbatim from the initial `/grill-with-docs` session on 2026-12-05._

---

Keep this in mind -- this is a large project. We will iterate over several sprints, each of which will have several issues generated. 

Kitchen Hero will be a Flutter app (for web on some tasks, for Tablet on other tasks, and even iPhone/Android for yet other tasks). The general idea is that it helps maintain accuracy, accountability, visibility, and profitability within a general Restaurant/Catering company. We are building specifically for Shelly's Indigenous Bistro, which offers about 20% of it's business for walk-in and SkipTheDishes traffic, and 80% of its business to catering clients.

The focus of this app, at least initially, is to help workers of various roles complete prep/cook/package/deliver tasks accurately, communicate accountability between roles, help drive down costs due to waste and missed orders/refunds, and increase visibility between roles on how each part contributes to the overall success of the company. 

I have several modules in mind, but am open to dialog regarding their effectiveness in achieving the goal stated. 

Flutter is chosen for it's consistent UI across device types. I would imagine there would be some backend service as well, which I would like to write in Dart, perhaps with DartFrog or another API framework.

As for modules, these include:
- we have several checklists for various duties already, on paper that staff do not use regularly. I would like to codify these checklists and make it convenient for staff to complete these checklists, as well as administrators to modify checklist templates, in order to start generating visibility into who completed what. There are even times when more than one person will contribute to a single checklist.
- monitoring equipment usage, self-reporting equipment condition, and managing training on equipment is a huge gap. Need a module for this, including the potential for guided self-training.
- Packaging may miss items, as they go by what is on an invoice; however, several invoice line-items (most, actually) include additional side dishes, utensils, standard cutlery sets (by weight and not count) and other add-on items. Packagers will need what they can prep in advance, how to label it, when to expect food items to be available for packing (both hot and cold), and when and to whom to package it for (a pick-up order, or a delivery driver)
- delivery drivers now require recording much more details about their trip, including odometer start, at the destination, and upon return, as well as condition of vehicle, purpose of trip, etc. The restaurant requires knowing where the delivery driver is, what stage they're at (going to destination, going to an optional second destination, returning, on an authorized non-delivery trip such as shopping or vehicle maintenance, or they have parked the van).
- cooks require checklists and easy recipe guidance, much of this domain I am unsure about at the moment, pending interviews.
- managers require setting up staff schedules, recording corrective actions, which may include photos, for today and for the future (up to two weeks, or sometimes more to help accommodate known demands or lulls in business volume)
- other features that we can think up in the future.
